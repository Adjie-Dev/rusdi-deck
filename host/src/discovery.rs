use crate::util::wide;
use std::{
    ffi::c_void,
    net::Ipv4Addr,
    sync::mpsc::{Receiver, RecvTimeoutError, SyncSender, sync_channel},
    time::Duration,
};
use windows::{
    Win32::{
        NetworkManagement::{
            Dns::{
                DNS_QUERY_REQUEST_VERSION1, DNS_SERVICE_INSTANCE, DNS_SERVICE_REGISTER_REQUEST,
                DnsServiceConstructInstance, DnsServiceDeRegister, DnsServiceFreeInstance,
                DnsServiceRegister,
            },
            IpHelper::{
                GAA_FLAG_SKIP_ANYCAST, GAA_FLAG_SKIP_DNS_SERVER, GAA_FLAG_SKIP_MULTICAST,
                GetAdaptersAddresses, IP_ADAPTER_ADDRESSES_LH,
            },
            Ndis::IfOperStatusUp,
        },
        Networking::WinSock::{AF_INET, SOCKADDR_IN},
    },
    core::{PCWSTR, PWSTR},
};

const SERVICE: &str = "_rusdideck._tcp.local";
const PENDING: u32 = 9506;
const CHECK_EVERY: Duration = Duration::from_secs(15);
const ANSWER: Duration = Duration::from_secs(3);

const ETHERNET: u32 = 6;
const WIFI: u32 = 71;

/// Mengumumkan PC di jaringan lewat layanan mDNS bawaan Windows, satu pendaftaran per kartu
/// jaringan. Pendaftaran diperbarui saat alamat berubah.
pub fn run(host_name: String, id: String, port: u16, stop: Receiver<()>) {
    let mut active: Vec<(Lan, Registration)> = Vec::new();
    loop {
        let wanted = lan_addresses();
        active.retain_mut(|(lan, registration)| {
            let keep = wanted.contains(lan);
            if !keep {
                registration.withdraw();
            }
            keep
        });
        for lan in wanted {
            if active.iter().any(|(known, _)| *known == lan) {
                continue;
            }
            match Registration::new(&host_name, &id, port, &lan) {
                Ok(registration) => {
                    crate::log!("diumumkan di {}:{port}", lan.address);
                    active.push((lan, registration));
                }
                Err(status) => crate::log!("gagal diumumkan di {}: kode {status}", lan.address),
            }
        }
        if !matches!(stop.recv_timeout(CHECK_EVERY), Err(RecvTimeoutError::Timeout)) {
            break;
        }
    }
    for (_, registration) in &mut active {
        registration.withdraw();
    }
}

#[derive(Debug, PartialEq)]
pub struct Lan {
    index: u32,
    pub address: Ipv4Addr,
}

struct Registration {
    request: Box<DNS_SERVICE_REGISTER_REQUEST>,
    answers: Receiver<u32>,
    // Dipegang selama Windows masih bisa memanggil balik.
    _sender: Box<SyncSender<u32>>,
}

impl Registration {
    fn new(host_name: &str, id: &str, port: u16, lan: &Lan) -> Result<Self, u32> {
        let service = wide(&format!("{}.{SERVICE}", label(host_name)));
        let host = wide(&format!("{host_name}.local"));
        let (keys, values) = ([wide("id"), wide("name")], [wide(id), wide(host_name)]);
        let keys = keys.each_ref().map(|k| PCWSTR(k.as_ptr()));
        let values = values.each_ref().map(|v| PCWSTR(v.as_ptr()));
        let ip = u32::from_ne_bytes(lan.address.octets());
        let instance = unsafe {
            DnsServiceConstructInstance(
                PCWSTR(service.as_ptr()),
                PCWSTR(host.as_ptr()),
                Some(&ip),
                None,
                port,
                0,
                0,
                keys.len() as u32,
                keys.as_ptr(),
                values.as_ptr(),
            )
        };
        if instance.is_null() {
            return Err(0);
        }

        let (sender, answers) = sync_channel(4);
        let sender = Box::new(sender);
        let request = Box::new(DNS_SERVICE_REGISTER_REQUEST {
            Version: DNS_QUERY_REQUEST_VERSION1.0,
            InterfaceIndex: lan.index,
            pServiceInstance: instance,
            pRegisterCompletionCallback: Some(answered),
            pQueryContext: (&raw const *sender) as *mut c_void,
            ..Default::default()
        });
        let registration = Self { request, answers, _sender: sender };
        let status = unsafe { DnsServiceRegister(&*registration.request, None) };
        if status != PENDING {
            unsafe { DnsServiceFreeInstance(instance) };
            return Err(status);
        }
        match registration.answers.recv_timeout(ANSWER) {
            Ok(0) => Ok(registration),
            Ok(status) => {
                unsafe { DnsServiceFreeInstance(instance) };
                Err(status)
            }
            // Belum ada jawaban: anggap berhasil, Windows masih memegang permintaannya.
            Err(_) => Ok(registration),
        }
    }

    fn withdraw(&mut self) {
        unsafe {
            if DnsServiceDeRegister(&*self.request, None) == PENDING
                && self.answers.recv_timeout(ANSWER).is_ok()
            {
                DnsServiceFreeInstance(self.request.pServiceInstance);
            }
        }
    }
}

unsafe extern "system" fn answered(
    status: u32,
    context: *const c_void,
    instance: *const DNS_SERVICE_INSTANCE,
) {
    unsafe {
        if !instance.is_null() {
            DnsServiceFreeInstance(instance);
        }
        let _ = (*context.cast::<SyncSender<u32>>()).try_send(status);
    }
}

/// Label DNS dibatasi 63 byte.
fn label(name: &str) -> &str {
    let mut end = name.len().min(63);
    while !name.is_char_boundary(end) {
        end -= 1;
    }
    &name[..end]
}

pub fn lan_addresses() -> Vec<Lan> {
    let flags = GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST | GAA_FLAG_SKIP_DNS_SERVER;
    let mut size = 16 * 1024u32;
    let mut found = Vec::new();
    for _ in 0..3 {
        // u64 menjaga perataan alamat yang diminta struktur ini.
        let mut buffer = vec![0u64; size as usize / 8 + 1];
        let first = buffer.as_mut_ptr().cast::<IP_ADAPTER_ADDRESSES_LH>();
        let status =
            unsafe { GetAdaptersAddresses(AF_INET.0 as u32, flags, None, Some(first), &mut size) };
        if status == 111 {
            continue;
        }
        if status != 0 {
            break;
        }
        let mut next = first;
        while let Some(adapter) = unsafe { next.as_ref() } {
            next = adapter.Next;
            let up = adapter.OperStatus == IfOperStatusUp;
            let names = [text(adapter.Description), text(adapter.FriendlyName)];
            if !up || !is_physical(adapter.IfType, &names) {
                continue;
            }
            let index = unsafe { adapter.Anonymous1.Anonymous.IfIndex };
            if let Some(address) = first_ipv4(adapter) {
                found.push(Lan { index, address });
            }
        }
        break;
    }
    found
}

fn first_ipv4(adapter: &IP_ADAPTER_ADDRESSES_LH) -> Option<Ipv4Addr> {
    let mut next = adapter.FirstUnicastAddress;
    while let Some(entry) = unsafe { next.as_ref() } {
        next = entry.Next;
        let socket = unsafe { entry.Address.lpSockaddr.cast::<SOCKADDR_IN>().as_ref() };
        if let Some(socket) = socket.filter(|s| s.sin_family == AF_INET) {
            let ip = Ipv4Addr::from(unsafe { socket.sin_addr.S_un.S_addr }.to_ne_bytes());
            if !ip.is_link_local() && !ip.is_loopback() {
                return Some(ip);
            }
        }
    }
    None
}

fn text(value: PWSTR) -> String {
    if value.is_null() { String::new() } else { unsafe { value.to_string().unwrap_or_default() } }
}

/// Kartu jaringan buatan VPN atau mesin virtual tidak bisa dijangkau dari HP.
fn is_physical(kind: u32, names: &[String]) -> bool {
    const VIRTUAL: [&str; 14] = [
        "hyper-v",
        "vethernet",
        "wsl",
        "docker",
        "vmware",
        "virtualbox",
        "vpn",
        "wireguard",
        "warp",
        "tap-",
        "wintun",
        "tailscale",
        "zerotier",
        "bluetooth",
    ];
    matches!(kind, ETHERNET | WIFI)
        && !names.iter().any(|n| {
            let n = n.to_lowercase();
            VIRTUAL.iter().any(|v| n.contains(v))
        })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn kartu_virtual_dilewati() {
        let names = |a: &str, b: &str| [a.to_string(), b.to_string()];
        assert!(is_physical(ETHERNET, &names("Realtek PCIe GbE Family Controller", "Ethernet 4")));
        assert!(is_physical(WIFI, &names("Intel(R) Wi-Fi 6", "Wi-Fi")));
        assert!(!is_physical(
            ETHERNET,
            &names("Hyper-V Virtual Ethernet Adapter", "vEthernet (WSL)")
        ));
        assert!(!is_physical(
            ETHERNET,
            &names("Cloudflare WARP Interface Tunnel", "CloudflareWARP")
        ));
        assert!(!is_physical(131, &names("Tunnel", "Tunnel")));
    }

    #[test]
    fn label_dipotong_di_batas_huruf() {
        assert_eq!(label("PC"), "PC");
        assert_eq!(label(&"Ã©".repeat(40)).len(), 62);
    }
}
