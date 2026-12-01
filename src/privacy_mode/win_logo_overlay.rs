#![cfg(windows)]

use std::sync::atomic::{AtomicIsize, Ordering};
use winapi::shared::minwindef::{BOOL, DWORD, LPARAM, LRESULT, UINT, WPARAM};
use winapi::shared::windef::{HBRUSH, HICON, HWND, RECT};
use winapi::um::libloaderapi::{GetModuleHandleA, GetModuleHandleW, GetProcAddress};
use winapi::um::winuser::*;

const WDA_EXCLUDEFROMCAPTURE: DWORD = 0x00000011;
const DI_NORMAL: UINT = 0x0003;
static OVERLAY_HWND: AtomicIsize = AtomicIsize::new(0);
static ICON_BYTES: &[u8] = include_bytes!("../../res/icon.ico");

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

unsafe fn load_embedded_icon(size: i32) -> HICON {
    // Parse ICO directory to find best PNG/BMP entry around `size`.
    if ICON_BYTES.len() < 6 {
        return std::ptr::null_mut();
    }
    let count = u16::from_le_bytes([ICON_BYTES[4], ICON_BYTES[5]]) as usize;
    let mut best_offset = 0usize;
    let mut best_len = 0usize;
    let mut best_diff = i32::MAX;
    for i in 0..count {
        let entry = 6 + i * 16;
        if entry + 16 > ICON_BYTES.len() {
            break;
        }
        let w = if ICON_BYTES[entry] == 0 {
            256
        } else {
            ICON_BYTES[entry] as i32
        };
        let bytes_in_res = u32::from_le_bytes([
            ICON_BYTES[entry + 8],
            ICON_BYTES[entry + 9],
            ICON_BYTES[entry + 10],
            ICON_BYTES[entry + 11],
        ]) as usize;
        let image_offset = u32::from_le_bytes([
            ICON_BYTES[entry + 12],
            ICON_BYTES[entry + 13],
            ICON_BYTES[entry + 14],
            ICON_BYTES[entry + 15],
        ]) as usize;
        if image_offset + bytes_in_res <= ICON_BYTES.len() {
            let diff = (w - size).abs();
            if diff < best_diff {
                best_diff = diff;
                best_offset = image_offset;
                best_len = bytes_in_res;
            }
        }
    }
    if best_len == 0 {
        return std::ptr::null_mut();
    }
    CreateIconFromResourceEx(
        ICON_BYTES[best_offset..best_offset + best_len].as_ptr() as *mut u8,
        best_len as DWORD,
        1,
        0x00030000,
        size,
        size,
        LR_DEFAULTCOLOR,
    )
}

unsafe extern "system" fn wnd_proc(
    hwnd: HWND,
    msg: UINT,
    w_param: WPARAM,
    l_param: LPARAM,
) -> LRESULT {
    match msg {
        WM_PAINT => {
            let mut ps: PAINTSTRUCT = std::mem::zeroed();
            let hdc = BeginPaint(hwnd, &mut ps);
            if !hdc.is_null() {
                let mut rect: RECT = std::mem::zeroed();
                GetClientRect(hwnd, &mut rect);
                // Fill with black brush
                FillRect(hdc, &rect, GetSysColorBrush(COLOR_WINDOWFRAME) as HBRUSH);
                let icon = load_embedded_icon(128);
                if !icon.is_null() {
                    let w = rect.right - rect.left;
                    let h = rect.bottom - rect.top;
                    let ix = (w - 128) / 2;
                    let iy = (h - 160) / 2;
                    DrawIconEx(hdc, ix, iy, icon, 128, 128, 0, std::ptr::null_mut(), DI_NORMAL);
                    DestroyIcon(icon);
                }
                let text = wide("MetDesk — Privacy Mode Active");
                let mut text_rect = RECT {
                    left: rect.left,
                    top: (rect.bottom - rect.top) / 2 + 64,
                    right: rect.right,
                    bottom: rect.bottom,
                };
                DrawTextW(
                    hdc,
                    text.as_ptr(),
                    -1,
                    &mut text_rect,
                    DT_CENTER | DT_SINGLELINE | DT_TOP,
                );
            }
            EndPaint(hwnd, &ps);
            0
        }
        WM_DESTROY => {
            OVERLAY_HWND.store(0, Ordering::SeqCst);
            PostQuitMessage(0);
            0
        }
        _ => DefWindowProcW(hwnd, msg, w_param, l_param),
    }
}

pub fn show() {
    if OVERLAY_HWND.load(Ordering::SeqCst) != 0 {
        return;
    }
    std::thread::spawn(|| unsafe {
        let hinstance = GetModuleHandleW(std::ptr::null());
        let class_name = wide("MetDeskPrivacyLogoOverlay");
        let wc = WNDCLASSW {
            style: CS_HREDRAW | CS_VREDRAW,
            lpfnWndProc: Some(wnd_proc),
            cbClsExtra: 0,
            cbWndExtra: 0,
            hInstance: hinstance,
            hIcon: std::ptr::null_mut(),
            hCursor: std::ptr::null_mut(),
            hbrBackground: std::ptr::null_mut(),
            lpszMenuName: std::ptr::null(),
            lpszClassName: class_name.as_ptr(),
        };
        RegisterClassW(&wc);

        let screen_w = GetSystemMetrics(SM_CXSCREEN);
        let screen_h = GetSystemMetrics(SM_CYSCREEN);
        let win_w = 420;
        let win_h = 260;
        let x = (screen_w - win_w) / 2;
        let y = (screen_h - win_h) / 2;

        let hwnd = CreateWindowExW(
            WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
            class_name.as_ptr(),
            wide("MetDesk").as_ptr(),
            WS_POPUP | WS_VISIBLE,
            x,
            y,
            win_w,
            win_h,
            std::ptr::null_mut(),
            std::ptr::null_mut(),
            hinstance,
            std::ptr::null_mut(),
        );
        if hwnd.is_null() {
            return;
        }
        // Exclude from remote screen capture so technician sees the real desktop.
        let user32 = GetModuleHandleA(b"user32.dll\0".as_ptr() as *const i8);
        if !user32.is_null() {
            let proc = GetProcAddress(user32, b"SetWindowDisplayAffinity\0".as_ptr() as *const i8);
            if !proc.is_null() {
                let set_affinity: extern "system" fn(HWND, DWORD) -> BOOL =
                    std::mem::transmute(proc);
                set_affinity(hwnd, WDA_EXCLUDEFROMCAPTURE);
            }
        }
        OVERLAY_HWND.store(hwnd as isize, Ordering::SeqCst);
        ShowWindow(hwnd, SW_SHOWNOACTIVATE);
        UpdateWindow(hwnd);

        let mut msg: MSG = std::mem::zeroed();
        while GetMessageW(&mut msg, std::ptr::null_mut(), 0, 0) > 0 {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    });
}

pub fn hide() {
    let raw = OVERLAY_HWND.swap(0, Ordering::SeqCst);
    if raw != 0 {
        unsafe {
            PostMessageW(raw as HWND, WM_CLOSE, 0, 0);
        }
    }
}
