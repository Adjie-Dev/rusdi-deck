//! Mengecilkan gambar dengan pembaca gambar bawaan Windows. Dipanggil di proses pembantu,
//! karena pustakanya tidak pernah dilepas lagi dari memori.

use crate::util::wide;
use windows::{
    Win32::{
        Foundation::{GENERIC_READ, GENERIC_WRITE, SIZE},
        Graphics::{
            Gdi::{DeleteObject, HPALETTE},
            Imaging::{
                CLSID_WICImagingFactory, GUID_ContainerFormatJpeg, GUID_ContainerFormatPng,
                GUID_WICPixelFormat24bppBGR, GUID_WICPixelFormat32bppBGRA, IWICBitmapFrameDecode,
                IWICBitmapSource, IWICImagingFactory, WICBitmapCacheOnLoad,
                WICBitmapDitherTypeNone, WICBitmapEncoderNoCache, WICBitmapInterpolationModeFant,
                WICBitmapPaletteTypeCustom, WICBitmapTransformRotate0, WICBitmapTransformRotate90,
                WICBitmapTransformRotate180, WICBitmapTransformRotate270,
                WICBitmapUsePremultipliedAlpha, WICDecodeMetadataCacheOnDemand,
            },
        },
        System::Com::{
            CLSCTX_INPROC_SERVER, COINIT_APARTMENTTHREADED, CoCreateInstance, CoInitializeEx,
            StructuredStorage::PROPVARIANT,
        },
        UI::Shell::{IShellItemImageFactory, SHCreateItemFromParsingName, SIIGBF_ICONONLY},
    },
    core::{Error, Interface, PCWSTR, Result, w},
};

/// Sisi ikon aplikasi yang diambil.
const ICON: i32 = 192;
/// Sisi terpanjang yang disimpan. Tombol terbesar di HP tidak pernah lebih lebar dari ini.
const LONGEST: u32 = 720;

/// Foto tetap JPEG supaya kecil, sisanya jadi PNG supaya bagian transparannya selamat.
pub fn shrink(from: &str, to: &str) -> Result<()> {
    let from = wide(from);
    unsafe {
        let factory = factory()?;
        let decoder = factory.CreateDecoderFromFilename(
            PCWSTR(from.as_ptr()),
            None,
            GENERIC_READ,
            WICDecodeMetadataCacheOnDemand,
        )?;
        let photo = decoder.GetContainerFormat()? == GUID_ContainerFormatJpeg;
        let frame = decoder.GetFrame(0)?;
        let (mut width, mut height) = (0, 0);
        frame.GetSize(&mut width, &mut height)?;
        let part = (f64::from(LONGEST) / f64::from(width.max(height).max(1))).min(1.0);
        let side = |n: u32| ((f64::from(n) * part).round() as u32).max(1);
        let scaler = factory.CreateBitmapScaler()?;
        scaler.Initialize(&frame, side(width), side(height), WICBitmapInterpolationModeFant)?;
        // Pemutar membaca acak, jadi hasil pengecilan disimpan dulu.
        let small = factory.CreateBitmapFromSource(&scaler, WICBitmapCacheOnLoad)?;
        let turned = factory.CreateBitmapFlipRotator()?;
        // Foto dari HP menyimpan arah putarnya sebagai catatan, bukan di titik gambarnya.
        let turn = match direction(&frame) {
            3 => WICBitmapTransformRotate180,
            6 => WICBitmapTransformRotate90,
            8 => WICBitmapTransformRotate270,
            _ => WICBitmapTransformRotate0,
        };
        turned.Initialize(&small, turn)?;
        write(&factory, &turned.cast()?, to, photo)
    }
}

/// Ikon seperti di Explorer untuk aplikasi, pintasan, folder, atau berkas apa pun.
pub fn icon_of(path: &str, to: &str) -> Result<()> {
    let path = wide(path);
    unsafe {
        let factory = factory()?;
        let item: IShellItemImageFactory =
            SHCreateItemFromParsingName(PCWSTR(path.as_ptr()), None)?;
        let bitmap = item.GetImage(SIZE { cx: ICON, cy: ICON }, SIIGBF_ICONONLY)?;
        let source = factory.CreateBitmapFromHBITMAP(
            bitmap,
            HPALETTE::default(),
            WICBitmapUsePremultipliedAlpha,
        );
        let done = source.and_then(|source| write(&factory, &source.cast()?, to, false));
        let _ = DeleteObject(bitmap.into());
        done
    }
}

unsafe fn factory() -> Result<IWICImagingFactory> {
    unsafe {
        let _ = CoInitializeEx(None, COINIT_APARTMENTTHREADED);
        CoCreateInstance(&CLSID_WICImagingFactory, None, CLSCTX_INPROC_SERVER)
    }
}

unsafe fn write(
    factory: &IWICImagingFactory,
    source: &IWICBitmapSource,
    to: &str,
    photo: bool,
) -> Result<()> {
    let to = wide(to);
    let (kind, mut format) = if photo {
        (GUID_ContainerFormatJpeg, GUID_WICPixelFormat24bppBGR)
    } else {
        (GUID_ContainerFormatPng, GUID_WICPixelFormat32bppBGRA)
    };
    unsafe {
        let plain = factory.CreateFormatConverter()?;
        let (dither, palette) = (WICBitmapDitherTypeNone, WICBitmapPaletteTypeCustom);
        plain.Initialize(source, &format, dither, None, 0.0, palette)?;
        let stream = factory.CreateStream()?;
        stream.InitializeFromFilename(PCWSTR(to.as_ptr()), GENERIC_WRITE.0)?;
        let encoder = factory.CreateEncoder(&kind, std::ptr::null())?;
        encoder.Initialize(&stream, WICBitmapEncoderNoCache)?;
        let mut page = None;
        encoder.CreateNewFrame(&mut page, std::ptr::null_mut())?;
        let page = page.ok_or_else(Error::empty)?;
        page.Initialize(None)?;
        let (mut width, mut height) = (0, 0);
        plain.GetSize(&mut width, &mut height)?;
        page.SetSize(width, height)?;
        page.SetPixelFormat(&mut format)?;
        page.WriteSource(&plain, std::ptr::null())?;
        page.Commit()?;
        encoder.Commit()
    }
}

/// Nilai EXIF Orientation. 1 berarti sudah tegak.
unsafe fn direction(frame: &IWICBitmapFrameDecode) -> u16 {
    let mut value = PROPVARIANT::default();
    let read = unsafe {
        frame
            .GetMetadataQueryReader()
            .and_then(|notes| notes.GetMetadataByName(w!("/app1/ifd/{ushort=274}"), &mut value))
    };
    read.ok().and_then(|()| u16::try_from(&value).ok()).unwrap_or(1)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// BMP 24 bit satu warna, tanpa perlu pustaka lain.
    fn bmp(width: u32, height: u32) -> Vec<u8> {
        let row = (width * 3).next_multiple_of(4);
        let size = row * height;
        let mut out = b"BM".to_vec();
        for n in [54 + size, 0, 54, 40, width, height] {
            out.extend(n.to_le_bytes());
        }
        out.extend([1, 0, 24, 0]);
        for n in [0, size, 0, 0, 0, 0] {
            out.extend(n.to_le_bytes());
        }
        out.resize((54 + size) as usize, 0x7F);
        out
    }

    #[test]
    fn gambar_besar_dikecilkan_jadi_png() {
        let dir = std::env::temp_dir().join(format!("rusdi-gambar-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let (from, to) = (dir.join("besar.bmp"), dir.join("kecil.png"));
        std::fs::write(&from, bmp(1440, 960)).unwrap();
        shrink(from.to_str().unwrap(), to.to_str().unwrap()).unwrap();
        let png = std::fs::read(&to).unwrap();
        assert_eq!(&png[1..4], b"PNG");
        let side = |at: usize| u32::from_be_bytes(png[at..at + 4].try_into().unwrap());
        assert_eq!((side(16), side(20)), (720, 480));
        icon_of(r"C:\Windows\explorer.exe", to.to_str().unwrap()).unwrap();
        let icon = std::fs::read(&to).unwrap();
        assert!(icon.starts_with(b"\x89PNG") && icon.len() > 1000);
        std::fs::write(&from, b"bukan gambar").unwrap();
        assert!(shrink(from.to_str().unwrap(), to.to_str().unwrap()).is_err());
        std::fs::remove_dir_all(dir).unwrap();
    }
}
