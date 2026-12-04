#![cfg(windows)]

use std::sync::atomic::{AtomicIsize, AtomicU32, AtomicU64, Ordering};
use std::sync::Mutex;
use winapi::shared::minwindef::{BOOL, DWORD, FALSE, LPARAM, LRESULT, TRUE, UINT, WPARAM};
use winapi::shared::windef::{HDC, HICON, HMONITOR, HWND, POINT, RECT};
use winapi::um::libloaderapi::{GetModuleHandleA, GetModuleHandleW, GetProcAddress};
use winapi::um::wingdi::{
    CreatePen, CreateSolidBrush, DeleteObject, Ellipse, GetStockObject, SelectObject, SetBkMode,
    SetTextColor, NULL_BRUSH, PS_SOLID, TRANSPARENT,
};
use winapi::um::winuser::*;

const WDA_EXCLUDEFROMCAPTURE: DWORD = 0x00000011;
const DI_NORMAL: UINT = 0x0003;
const WM_NCHITTEST_MSG: UINT = 0x0084;
const HTTRANSPARENT_VAL: LRESULT = -1;
const TIMER_TOPMOST_ID: usize = 1;
const TIMER_SPOTLIGHT_ID: usize = 2;

unsafe extern "system" fn collect_monitors_proc(
    hmon: HMONITOR,
    _hdc: HDC,
    _rect: *mut RECT,
    lparam: LPARAM,
) -> BOOL {
    let rects = &mut *(lparam as *mut Vec<RECT>);
    let mut mi: MONITORINFO = std::mem::zeroed();
    mi.cbSize = std::mem::size_of::<MONITORINFO>() as DWORD;
    if GetMonitorInfoW(hmon, &mut mi) != FALSE {
        rects.push(mi.rcMonitor);
    }
    TRUE
}

unsafe fn get_all_monitor_rects() -> Vec<RECT> {
    let mut rects: Vec<RECT> = Vec::new();
    EnumDisplayMonitors(
        std::ptr::null_mut(),
        std::ptr::null(),
        Some(collect_monitors_proc),
        &mut rects as *mut Vec<RECT> as LPARAM,
    );
    rects
}

static OVERLAY_CHILD: Mutex<Option<std::process::Child>> = Mutex::new(None);
static OVERLAY_HWND: AtomicIsize = AtomicIsize::new(0);
static LAST_SPOTLIGHT_MS: AtomicU64 = AtomicU64::new(0);
static SPOTLIGHT_FRAME: AtomicU32 = AtomicU32::new(0);
static ICON_BYTES: &[u8] = include_bytes!("../../res/icon.ico");

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

fn spawn_in_user_session(arg: &str) -> Option<std::process::Child> {
    let args = vec![arg];
    if crate::platform::is_root() {
        if let Ok(Some(child)) = crate::platform::run_as_user(args.clone()) {
            return Some(child);
        }
    }
    crate::run_me(args).ok()
}

/// Called from service/server when privacy mode turns ON.
/// Launches `--metdesk-privacy-overlay` inside the active user desktop session (Session 1)
/// so both the Metsim logo window AND the Session-1 keyboard/mouse lock hook work even
/// when MetDesk runs as a Windows Service in Session 0.
pub fn show() {
    let mut guard = OVERLAY_CHILD.lock().unwrap();
    if let Some(child) = guard.as_mut() {
        if let Ok(None) = child.try_wait() {
            return;
        }
    }
    *guard = spawn_in_user_session("--metdesk-privacy-overlay");
}

/// Called from service/server when privacy mode turns OFF.
pub fn hide() {
    let mut guard = OVERLAY_CHILD.lock().unwrap();
    if let Some(mut child) = guard.take() {
        let _ = child.kill();
        let _ = child.wait();
    }
    // Also post WM_CLOSE in case an overlay window lives in the current session.
    unsafe {
        let class_name = wide("MetDeskPrivacyLogoOverlay");
        let hwnd = FindWindowW(class_name.as_ptr(), std::ptr::null());
        if !hwnd.is_null() {
            PostMessageW(hwnd, WM_CLOSE, 0, 0);
        }
    }
}

/// Trigger a visible crimson spotlight pulse around the cursor on the customer's desktop.
pub fn trigger_spotlight() {
    let now_ms = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0);
    let prev = LAST_SPOTLIGHT_MS.load(Ordering::SeqCst);
    if now_ms.saturating_sub(prev) < 250 {
        return;
    }
    LAST_SPOTLIGHT_MS.store(now_ms, Ordering::SeqCst);
    std::thread::spawn(|| {
        let _ = spawn_in_user_session("--metdesk-spotlight");
    });
}

unsafe fn load_embedded_icon(size: i32) -> HICON {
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

unsafe fn exclude_from_capture(hwnd: HWND) {
    let user32 = GetModuleHandleA(b"user32.dll\0".as_ptr() as *const i8);
    if !user32.is_null() {
        let proc = GetProcAddress(user32, b"SetWindowDisplayAffinity\0".as_ptr() as *const i8);
        if !proc.is_null() {
            let set_affinity: extern "system" fn(HWND, DWORD) -> BOOL = std::mem::transmute(proc);
            set_affinity(hwnd, WDA_EXCLUDEFROMCAPTURE);
        }
    }
}

unsafe extern "system" fn privacy_wnd_proc(
    hwnd: HWND,
    msg: UINT,
    w_param: WPARAM,
    l_param: LPARAM,
) -> LRESULT {
    match msg {
        WM_NCHITTEST_MSG => HTTRANSPARENT_VAL,
        WM_TIMER => {
            if w_param == TIMER_TOPMOST_ID {
                SetWindowPos(
                    hwnd,
                    HWND_TOPMOST,
                    0,
                    0,
                    0,
                    0,
                    SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE,
                );
            }
            0
        }
        WM_PAINT => {
            let mut ps: PAINTSTRUCT = std::mem::zeroed();
            let hdc = BeginPaint(hwnd, &mut ps);
            if !hdc.is_null() {
                let mut rect: RECT = std::mem::zeroed();
                GetClientRect(hwnd, &mut rect);
                // MetsimWeb Deep Space Navy background (BGR for #0B1121 = 0x0021110B)
                let bg_brush = CreateSolidBrush(0x0021110B);
                FillRect(hdc, &rect, bg_brush);
                DeleteObject(bg_brush as _);

                let vx = GetSystemMetrics(SM_XVIRTUALSCREEN);
                let vy = GetSystemMetrics(SM_YVIRTUALSCREEN);
                let mut monitors = get_all_monitor_rects();
                if monitors.is_empty() {
                    monitors.push(RECT {
                        left: 0,
                        top: 0,
                        right: GetSystemMetrics(SM_CXSCREEN),
                        bottom: GetSystemMetrics(SM_CYSCREEN),
                    });
                }

                // Prefer 128x128 32-bit DIB icon inside res/icon.ico (guaranteed on all Windows)
                let icon = load_embedded_icon(128);
                // MetsimWeb Electric Blue ring (BGR for #3B82F6 = 0x00F6823B)
                let ring_pen = CreatePen(PS_SOLID as _, 5, 0x00F6823B);
                let inner_brush = CreateSolidBrush(0x002A170F); // #0F172A card fill
                let title_text = wide("METDESK  —  Gizlilik Modu Aktif");
                let sub_text = wide("Ekran geçici olarak kilitlendi • Uzak teknik destek devam ediyor");

                for m in &monitors {
                    let cx = (m.left + m.right) / 2 - vx;
                    let cy = (m.top + m.bottom) / 2 - vy;

                    let old_pen = SelectObject(hdc, ring_pen as _);
                    let old_brush = SelectObject(hdc, inner_brush as _);
                    Ellipse(hdc, cx - 116, cy - 156, cx + 116, cy + 76);
                    SelectObject(hdc, old_brush);
                    SelectObject(hdc, old_pen);

                    if !icon.is_null() {
                        DrawIconEx(
                            hdc,
                            cx - 76,
                            cy - 116,
                            icon,
                            152,
                            152,
                            0,
                            std::ptr::null_mut(),
                            DI_NORMAL,
                        );
                    }

                    SetBkMode(hdc, TRANSPARENT as _);
                    SetTextColor(hdc, 0x00FCFAF8);
                    let mut text_rect = RECT {
                        left: cx - 360,
                        top: cy + 96,
                        right: cx + 360,
                        bottom: cy + 132,
                    };
                    DrawTextW(
                        hdc,
                        title_text.as_ptr(),
                        -1,
                        &mut text_rect,
                        DT_CENTER | DT_SINGLELINE | DT_TOP,
                    );

                    SetTextColor(hdc, 0x00B8A394);
                    let mut sub_rect = RECT {
                        left: cx - 360,
                        top: cy + 130,
                        right: cx + 360,
                        bottom: cy + 164,
                    };
                    DrawTextW(
                        hdc,
                        sub_text.as_ptr(),
                        -1,
                        &mut sub_rect,
                        DT_CENTER | DT_SINGLELINE | DT_TOP,
                    );
                }

                if !icon.is_null() {
                    DestroyIcon(icon);
                }
                DeleteObject(ring_pen as _);
                DeleteObject(inner_brush as _);
            }
            EndPaint(hwnd, &ps);
            0
        }
        WM_DESTROY => {
            KillTimer(hwnd, TIMER_TOPMOST_ID);
            OVERLAY_HWND.store(0, Ordering::SeqCst);
            PostQuitMessage(0);
            0
        }
        _ => DefWindowProcW(hwnd, msg, w_param, l_param),
    }
}

/// Entrypoint for `MetDesk.exe --metdesk-privacy-overlay` (runs in Session 1).
pub fn run_overlay_process() {
    // Install Session-1 low-level keyboard & mouse hook that blocks ALL local keys
    // (including Ctrl+P) while allowing remote technician input through.
    let _ = super::win_input::hook();
    unsafe {
        let hinstance = GetModuleHandleW(std::ptr::null());
        let class_name = wide("MetDeskPrivacyLogoOverlay");
        let wc = WNDCLASSW {
            style: CS_HREDRAW | CS_VREDRAW,
            lpfnWndProc: Some(privacy_wnd_proc),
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

        let vx = GetSystemMetrics(SM_XVIRTUALSCREEN);
        let vy = GetSystemMetrics(SM_YVIRTUALSCREEN);
        let vw = GetSystemMetrics(SM_CXVIRTUALSCREEN);
        let vh = GetSystemMetrics(SM_CYVIRTUALSCREEN);
        let win_w = if vw > 0 { vw } else { GetSystemMetrics(SM_CXSCREEN) };
        let win_h = if vh > 0 { vh } else { GetSystemMetrics(SM_CYSCREEN) };

        // CRITICAL: WS_EX_LAYERED | WS_EX_TRANSPARENT makes the window 100% click-through
        // so the remote technician's mouse clicks reach apps underneath, while LWA_ALPHA=255
        // keeps it 100% opaque to the local screen and WDA_EXCLUDEFROMCAPTURE hides it from
        // the remote screen stream!
        let hwnd = CreateWindowExW(
            WS_EX_LAYERED
                | WS_EX_TRANSPARENT
                | WS_EX_TOPMOST
                | WS_EX_TOOLWINDOW
                | WS_EX_NOACTIVATE,
            class_name.as_ptr(),
            wide("MetDesk Privacy Mode").as_ptr(),
            WS_POPUP | WS_VISIBLE,
            vx,
            vy,
            win_w,
            win_h,
            std::ptr::null_mut(),
            std::ptr::null_mut(),
            hinstance,
            std::ptr::null_mut(),
        );
        if !hwnd.is_null() {
            SetLayeredWindowAttributes(hwnd, 0, 255, LWA_ALPHA);
            exclude_from_capture(hwnd);
            OVERLAY_HWND.store(hwnd as isize, Ordering::SeqCst);
            SetTimer(hwnd, TIMER_TOPMOST_ID, 200, None);
            ShowWindow(hwnd, SW_SHOWNOACTIVATE);
            UpdateWindow(hwnd);

            let mut msg: MSG = std::mem::zeroed();
            while GetMessageW(&mut msg, std::ptr::null_mut(), 0, 0) > 0 {
                TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }
        }
    }
    let _ = super::win_input::unhook();
}

unsafe extern "system" fn spotlight_wnd_proc(
    hwnd: HWND,
    msg: UINT,
    w_param: WPARAM,
    l_param: LPARAM,
) -> LRESULT {
    match msg {
        WM_TIMER => {
            if w_param == TIMER_SPOTLIGHT_ID {
                let frame = SPOTLIGHT_FRAME.fetch_add(1, Ordering::SeqCst) + 1;
                if frame >= 22 {
                    KillTimer(hwnd, TIMER_SPOTLIGHT_ID);
                    DestroyWindow(hwnd);
                } else {
                    let alpha = ((22 - frame) * 240 / 22).clamp(20, 240) as u8;
                    SetLayeredWindowAttributes(
                        hwnd,
                        0x00010101,
                        alpha,
                        LWA_COLORKEY | LWA_ALPHA,
                    );
                    InvalidateRect(hwnd, std::ptr::null(), 1);
                }
            }
            0
        }
        WM_PAINT => {
            let mut ps: PAINTSTRUCT = std::mem::zeroed();
            let hdc = BeginPaint(hwnd, &mut ps);
            if !hdc.is_null() {
                let mut rect: RECT = std::mem::zeroed();
                GetClientRect(hwnd, &mut rect);
                // Color-key transparent background (RGB 1,1,1)
                let key_brush = CreateSolidBrush(0x00010101);
                FillRect(hdc, &rect, key_brush);
                DeleteObject(key_brush as _);

                let frame = SPOTLIGHT_FRAME.load(Ordering::SeqCst) as i32;
                let cx = (rect.right - rect.left) / 2;
                let cy = (rect.bottom - rect.top) / 2;
                let r_outer = 18 + frame * 3;
                let r_inner = 10 + frame * 2;

                let old_brush = SelectObject(hdc, GetStockObject(NULL_BRUSH as _));
                // Outer glowing MetsimWeb Electric Blue ring (BGR for #3B82F6 = 0x00F6823B)
                let pen_outer = CreatePen(PS_SOLID as _, 6, 0x00F6823B);
                let old_pen = SelectObject(hdc, pen_outer as _);
                Ellipse(hdc, cx - r_outer, cy - r_outer, cx + r_outer, cy + r_outer);

                // Inner bright sky-blue ring (BGR for #93C5FD = 0x00FDC593)
                let pen_inner = CreatePen(PS_SOLID as _, 3, 0x00FDC593);
                SelectObject(hdc, pen_inner as _);
                Ellipse(hdc, cx - r_inner, cy - r_inner, cx + r_inner, cy + r_inner);

                SelectObject(hdc, old_pen);
                SelectObject(hdc, old_brush);
                DeleteObject(pen_outer as _);
                DeleteObject(pen_inner as _);
            }
            EndPaint(hwnd, &ps);
            0
        }
        WM_DESTROY => {
            PostQuitMessage(0);
            0
        }
        _ => DefWindowProcW(hwnd, msg, w_param, l_param),
    }
}

/// Entrypoint for `MetDesk.exe --metdesk-spotlight` (runs in Session 1).
pub fn run_spotlight_process() {
    SPOTLIGHT_FRAME.store(0, Ordering::SeqCst);
    unsafe {
        let mut pt = POINT { x: 0, y: 0 };
        if GetCursorPos(&mut pt) == 0 {
            return;
        }
        let hinstance = GetModuleHandleW(std::ptr::null());
        let class_name = wide("MetDeskCtrlSpotlight");
        let wc = WNDCLASSW {
            style: CS_HREDRAW | CS_VREDRAW,
            lpfnWndProc: Some(spotlight_wnd_proc),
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

        let size = 200;
        let hwnd = CreateWindowExW(
            WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
            class_name.as_ptr(),
            wide("MetDesk Spotlight").as_ptr(),
            WS_POPUP | WS_VISIBLE,
            pt.x - size / 2,
            pt.y - size / 2,
            size,
            size,
            std::ptr::null_mut(),
            std::ptr::null_mut(),
            hinstance,
            std::ptr::null_mut(),
        );
        if !hwnd.is_null() {
            SetLayeredWindowAttributes(hwnd, 0x00010101, 240, LWA_COLORKEY | LWA_ALPHA);
            // Exclude spotlight from DXGI screen capture so ONLY the remote customer sees it,
            // never the controller who pressed Ctrl!
            exclude_from_capture(hwnd);
            ShowWindow(hwnd, SW_SHOWNOACTIVATE);
            UpdateWindow(hwnd);
            SetTimer(hwnd, TIMER_SPOTLIGHT_ID, 28, None);

            let mut msg: MSG = std::mem::zeroed();
            while GetMessageW(&mut msg, std::ptr::null_mut(), 0, 0) > 0 {
                TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }
        }
    }
}
