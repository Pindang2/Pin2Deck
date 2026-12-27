use std::ffi::OsStr;
use std::os::windows::ffi::OsStrExt;
use std::ptr::null_mut;

use windows::Win32::Graphics::Gdi::{
    BI_RGB, BITMAPINFO, BITMAPINFOHEADER, CreateCompatibleDC, CreateDIBSection, DIB_RGB_COLORS,
    DeleteDC, DeleteObject, SelectObject,
};
use windows::Win32::Storage::FileSystem::FILE_FLAGS_AND_ATTRIBUTES;
use windows::Win32::UI::Shell::{SHFILEINFOW, SHGFI_ICON, SHGetFileInfoW};
use windows::Win32::UI::WindowsAndMessaging::{DI_NORMAL, DestroyIcon, DrawIconEx};
use windows::core::PCWSTR;

const SIZE: u32 = 32;

pub fn for_executable(file: &OsStr) -> Option<Vec<u8>> {
    let name: Vec<u16> = file.encode_wide().chain([0]).collect();
    let mut info = SHFILEINFOW::default();
    if unsafe {
        SHGetFileInfoW(
            PCWSTR(name.as_ptr()),
            FILE_FLAGS_AND_ATTRIBUTES(0),
            Some(&mut info),
            size_of::<SHFILEINFOW>() as u32,
            SHGFI_ICON,
        )
    } == 0
        || info.hIcon.is_invalid()
    {
        return None;
    }
    let icon = info.hIcon;
    let pixels = unsafe {
        (|| {
            let dc = CreateCompatibleDC(None);
            if dc.is_invalid() {
                return None;
            }
            let mut bytes = null_mut();
            let bitmap_info = BITMAPINFO {
                bmiHeader: BITMAPINFOHEADER {
                    biSize: size_of::<BITMAPINFOHEADER>() as u32,
                    biWidth: SIZE as i32,
                    biHeight: -(SIZE as i32),
                    biPlanes: 1,
                    biBitCount: 32,
                    biCompression: BI_RGB.0,
                    ..Default::default()
                },
                ..Default::default()
            };
            let bitmap =
                CreateDIBSection(Some(dc), &bitmap_info, DIB_RGB_COLORS, &mut bytes, None, 0);
            let result = if let Ok(bitmap) = bitmap {
                let old = SelectObject(dc, bitmap.into());
                if !bytes.is_null() {
                    std::ptr::write_bytes(bytes.cast::<u8>(), 0, (SIZE * SIZE * 4) as usize);
                }
                let drawn =
                    DrawIconEx(dc, 0, 0, icon, SIZE as i32, SIZE as i32, 0, None, DI_NORMAL)
                        .is_ok();
                let data = if drawn && !bytes.is_null() {
                    Some(
                        std::slice::from_raw_parts(bytes.cast::<u8>(), (SIZE * SIZE * 4) as usize)
                            .to_vec(),
                    )
                } else {
                    None
                };
                SelectObject(dc, old);
                let _ = DeleteObject(bitmap.into());
                data
            } else {
                None
            };
            let _ = DeleteDC(dc);
            result
        })()
    };
    let _ = unsafe { DestroyIcon(icon) };
    let mut pixels = pixels?;
    let has_alpha = pixels.as_chunks::<4>().0.iter().any(|pixel| pixel[3] != 0);
    for pixel in pixels.as_chunks_mut::<4>().0 {
        pixel.swap(0, 2);
        if !has_alpha {
            pixel[3] = if pixel[..3].iter().any(|channel| *channel != 0) {
                255
            } else {
                0
            };
        } else if pixel[3] > 0 && pixel[3] < 255 {
            let alpha = u16::from(pixel[3]);
            for channel in &mut pixel[..3] {
                *channel = (u16::from(*channel) * 255 / alpha).min(255) as u8;
            }
        }
    }
    let mut encoded = Vec::new();
    {
        let mut encoder = png::Encoder::new(&mut encoded, SIZE, SIZE);
        encoder.set_color(png::ColorType::Rgba);
        encoder
            .write_header()
            .ok()?
            .write_image_data(&pixels)
            .ok()?;
    }
    Some(encoded)
}
