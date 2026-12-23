use std::{thread::sleep, time::Duration};
use windows::Win32::UI::Input::KeyboardAndMouse::*;

/// Program yang memantau hotkey (Discord, game) sering melewatkan ketukan yang terlalu singkat.
const HOLD: Duration = Duration::from_millis(35);

pub fn press(combo: &str) -> Result<(), String> {
    let keys = parse(combo)?;
    let down: Vec<_> = keys.iter().map(|k| key(*k, false)).collect();
    let up: Vec<_> = keys.iter().rev().map(|k| key(*k, true)).collect();
    let pressed = send(&down);
    sleep(HOLD);
    // Tombol selalu dilepas, juga kalau penekanannya ditolak, supaya tidak ada yang nyangkut.
    send(&up).and(pressed)
}

pub fn type_text(text: &str) -> Result<(), String> {
    let inputs: Vec<_> = text
        .replace("\r\n", "\n")
        .encode_utf16()
        .flat_map(|unit| match unit {
            0x0a => [key(VK_RETURN, false), key(VK_RETURN, true)],
            _ => [unicode(unit, false), unicode(unit, true)],
        })
        .collect();
    inputs.chunks(100).try_for_each(send)
}

fn send(inputs: &[INPUT]) -> Result<(), String> {
    let sent = unsafe { SendInput(inputs, size_of::<INPUT>() as i32) };
    if sent as usize == inputs.len() {
        Ok(())
    } else {
        Err("Windows menolak; jendela yang aktif mungkin berjalan sebagai administrator".into())
    }
}

fn key(vk: VIRTUAL_KEY, up: bool) -> INPUT {
    let scan = unsafe { MapVirtualKeyW(u32::from(vk.0), MAPVK_VK_TO_VSC_EX) };
    let mut flags = KEYBD_EVENT_FLAGS(0);
    if scan & 0xff00 != 0 || is_extended(vk) {
        flags |= KEYEVENTF_EXTENDEDKEY;
    }
    input(vk, scan as u16, flags, up)
}

fn unicode(unit: u16, up: bool) -> INPUT {
    input(VIRTUAL_KEY(0), unit, KEYEVENTF_UNICODE, up)
}

fn input(vk: VIRTUAL_KEY, scan: u16, mut flags: KEYBD_EVENT_FLAGS, up: bool) -> INPUT {
    if up {
        flags |= KEYEVENTF_KEYUP;
    }
    INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 {
            ki: KEYBDINPUT { wVk: vk, wScan: scan, dwFlags: flags, time: 0, dwExtraInfo: 0 },
        },
    }
}

fn is_extended(vk: VIRTUAL_KEY) -> bool {
    matches!(
        vk,
        VK_UP
            | VK_DOWN
            | VK_LEFT
            | VK_RIGHT
            | VK_HOME
            | VK_END
            | VK_PRIOR
            | VK_NEXT
            | VK_INSERT
            | VK_DELETE
            | VK_LWIN
            | VK_RWIN
            | VK_APPS
            | VK_DIVIDE
            | VK_SNAPSHOT
            | VK_NUMLOCK
    )
}

/// Mengartikan tulisan seperti `ctrl+shift+m`.
fn parse(combo: &str) -> Result<Vec<VIRTUAL_KEY>, String> {
    let keys = combo
        .split('+')
        .map(|name| {
            let name = name.trim().to_lowercase();
            named(&name).ok_or_else(|| format!("tombol '{name}' tidak dikenal"))
        })
        .collect::<Result<Vec<_>, _>>()?;
    Ok(keys)
}

fn named(name: &str) -> Option<VIRTUAL_KEY> {
    if let [c @ (b'a'..=b'z' | b'0'..=b'9')] = name.as_bytes() {
        return Some(VIRTUAL_KEY(u16::from(c.to_ascii_uppercase())));
    }
    let number = |prefix: &str| name.strip_prefix(prefix).and_then(|n| n.parse::<u16>().ok());
    if let Some(n @ 1..=24) = number("f") {
        return Some(VIRTUAL_KEY(VK_F1.0 + n - 1));
    }
    if let Some(n @ 0..=9) = number("num") {
        return Some(VIRTUAL_KEY(VK_NUMPAD0.0 + n));
    }
    Some(match name {
        "ctrl" => VK_CONTROL,
        "shift" => VK_SHIFT,
        "alt" => VK_MENU,
        "win" => VK_LWIN,
        "enter" => VK_RETURN,
        "esc" => VK_ESCAPE,
        "tab" => VK_TAB,
        "space" => VK_SPACE,
        "backspace" => VK_BACK,
        "delete" => VK_DELETE,
        "insert" => VK_INSERT,
        "home" => VK_HOME,
        "end" => VK_END,
        "pageup" => VK_PRIOR,
        "pagedown" => VK_NEXT,
        "up" => VK_UP,
        "down" => VK_DOWN,
        "left" => VK_LEFT,
        "right" => VK_RIGHT,
        "printscreen" => VK_SNAPSHOT,
        "pause" => VK_PAUSE,
        "capslock" => VK_CAPITAL,
        "numlock" => VK_NUMLOCK,
        "scrolllock" => VK_SCROLL,
        "menu" => VK_APPS,
        "plus" => VK_OEM_PLUS,
        "minus" => VK_OEM_MINUS,
        "comma" => VK_OEM_COMMA,
        "period" => VK_OEM_PERIOD,
        "slash" => VK_OEM_2,
        "backquote" => VK_OEM_3,
        "semicolon" => VK_OEM_1,
        "quote" => VK_OEM_7,
        "bracketleft" => VK_OEM_4,
        "bracketright" => VK_OEM_6,
        "backslash" => VK_OEM_5,
        "numadd" => VK_ADD,
        "numsubtract" => VK_SUBTRACT,
        "nummultiply" => VK_MULTIPLY,
        "numdivide" => VK_DIVIDE,
        "numdecimal" => VK_DECIMAL,
        "media_play" => VK_MEDIA_PLAY_PAUSE,
        "media_next" => VK_MEDIA_NEXT_TRACK,
        "media_previous" => VK_MEDIA_PREV_TRACK,
        "media_stop" => VK_MEDIA_STOP,
        _ => return None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn kombinasi_tombol() {
        assert_eq!(parse("Ctrl + Shift+M").unwrap(), [VK_CONTROL, VK_SHIFT, VIRTUAL_KEY(0x4d)]);
        assert_eq!(parse("f24").unwrap(), [VK_F24]);
        assert_eq!(parse("num7").unwrap(), [VK_NUMPAD7]);
        assert_eq!(parse("numlock").unwrap(), [VK_NUMLOCK]);
        // Semua nama yang bisa dihasilkan editor.
        let names = "enter esc backspace tab space minus plus bracketleft bracketright backslash \
            semicolon quote backquote comma period slash capslock printscreen scrolllock pause insert \
            home pageup delete end pagedown right left down up numlock numdivide nummultiply \
            numsubtract numadd numdecimal menu ctrl shift alt win";
        for name in names.split_whitespace() {
            assert!(parse(name).is_ok(), "{name}");
        }
        for bad in ["", "ctrl+", "f25", "f0", "num10", "é", "ctrl+entah"] {
            assert!(parse(bad).is_err(), "{bad}");
        }
    }
}
