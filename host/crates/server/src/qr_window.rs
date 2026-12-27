use std::error::Error;
use std::io;
use std::ptr::{null, null_mut};

use qrcode::{Color, QrCode};
use windows_sys::Win32::Foundation::{
    ERROR_CLASS_ALREADY_EXISTS, GetLastError, HWND, LPARAM, LRESULT, RECT, WPARAM,
};
use windows_sys::Win32::Graphics::Gdi::{
    BLACK_BRUSH, BeginPaint, EndPaint, FillRect, GetStockObject, PAINTSTRUCT, WHITE_BRUSH,
};
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::UI::WindowsAndMessaging::{
    CREATESTRUCTW, CW_USEDEFAULT, CreateWindowExW, DefWindowProcW, DestroyWindow, GWLP_USERDATA,
    GetClientRect, GetWindowLongPtrW, IDC_ARROW, LoadCursorW, RegisterClassW, SW_HIDE, SW_SHOW,
    SetForegroundWindow, SetWindowLongPtrW, ShowWindow, WM_CLOSE, WM_NCCREATE, WM_PAINT, WNDCLASSW,
    WS_CAPTION, WS_OVERLAPPED, WS_SYSMENU,
};

pub struct PairingWindow {
    hwnd: HWND,
    _code: Box<QrCode>,
}

impl PairingWindow {
    pub fn open(payload: &str) -> Result<Self, Box<dyn Error>> {
        let code = Box::new(QrCode::new(payload.as_bytes())?);
        let class: Vec<u16> = "Pin2DeckPairingWindow".encode_utf16().chain([0]).collect();
        let title: Vec<u16> = crate::language::tr("Pin2Deck phone pairing QR code")
            .encode_utf16()
            .chain([0])
            .collect();
        let hwnd = unsafe {
            let instance = GetModuleHandleW(null());
            let window_class = WNDCLASSW {
                lpfnWndProc: Some(window_proc),
                hInstance: instance,
                hCursor: LoadCursorW(null_mut(), IDC_ARROW),
                lpszClassName: class.as_ptr(),
                ..Default::default()
            };
            if RegisterClassW(&window_class) == 0 && GetLastError() != ERROR_CLASS_ALREADY_EXISTS {
                return Err(io::Error::last_os_error().into());
            }
            let hwnd = CreateWindowExW(
                0,
                class.as_ptr(),
                title.as_ptr(),
                WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU,
                CW_USEDEFAULT,
                CW_USEDEFAULT,
                520,
                552,
                null_mut(),
                null_mut(),
                instance,
                (&*code as *const QrCode).cast(),
            );
            if hwnd.is_null() {
                return Err(io::Error::last_os_error().into());
            }
            ShowWindow(hwnd, SW_SHOW);
            SetForegroundWindow(hwnd);
            hwnd
        };
        Ok(Self { hwnd, _code: code })
    }
}

impl Drop for PairingWindow {
    fn drop(&mut self) {
        // 창을 먼저 닫아 Win32 페인트 처리기의 QR 참조가 끝나도록 한다.
        unsafe { DestroyWindow(self.hwnd) };
    }
}

unsafe extern "system" fn window_proc(
    hwnd: HWND,
    message: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    unsafe {
        match message {
            WM_NCCREATE => {
                let create = &*(lparam as *const CREATESTRUCTW);
                SetWindowLongPtrW(hwnd, GWLP_USERDATA, create.lpCreateParams as isize);
                DefWindowProcW(hwnd, message, wparam, lparam)
            }
            WM_CLOSE => {
                ShowWindow(hwnd, SW_HIDE);
                0
            }
            WM_PAINT => {
                let mut paint = PAINTSTRUCT::default();
                let hdc = BeginPaint(hwnd, &mut paint);
                if !hdc.is_null() {
                    let mut area = RECT::default();
                    GetClientRect(hwnd, &mut area);
                    FillRect(hdc, &area, GetStockObject(WHITE_BRUSH));
                    if let Some(code) =
                        (GetWindowLongPtrW(hwnd, GWLP_USERDATA) as *const QrCode).as_ref()
                    {
                        let width = code.width() as i32;
                        let pixels = area.right.min(area.bottom) / (width + 8);
                        let left = (area.right - width * pixels) / 2;
                        let top = (area.bottom - width * pixels) / 2;
                        let black = GetStockObject(BLACK_BRUSH);
                        for y in 0..width {
                            for x in 0..width {
                                if code[(x as usize, y as usize)] == Color::Dark {
                                    let x = left + x * pixels;
                                    let y = top + y * pixels;
                                    FillRect(
                                        hdc,
                                        &RECT {
                                            left: x,
                                            top: y,
                                            right: x + pixels,
                                            bottom: y + pixels,
                                        },
                                        black,
                                    );
                                }
                            }
                        }
                    }
                }
                EndPaint(hwnd, &paint);
                0
            }
            _ => DefWindowProcW(hwnd, message, wparam, lparam),
        }
    }
}
