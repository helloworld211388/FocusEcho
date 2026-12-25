// A non-activating, native timer. It stays alive when the WebView is dropped.
use crate::{
    app::{Event, Proxy},
    apps::wide,
    model::{Result, clock},
};
use std::{
    cell::Cell,
    ptr::{null, null_mut},
};
use windows_sys::{
    Win32::{
        Foundation::*,
        Graphics::Gdi::*,
        System::{LibraryLoader::GetModuleHandleW, Threading::CreateMutexW},
        UI::{HiDpi::*, WindowsAndMessaging::*},
    },
    core::w,
};

const CLASS: *const u16 = w!("FocusEcho.TimerPanel");
const REOPEN: u32 = WM_APP + 1;
pub fn first_instance() -> bool {
    unsafe {
        // The kernel releases the handle when this process exits.
        let mutex = CreateMutexW(null(), 0, w!("Local\\FocusEcho.Windows"));
        if !mutex.is_null() && GetLastError() == ERROR_ALREADY_EXISTS {
            let panel = FindWindowW(CLASS, null());
            if !panel.is_null() {
                let mut pid = 0;
                GetWindowThreadProcessId(panel, &mut pid);
                AllowSetForegroundWindow(pid);
                PostMessageW(panel, REOPEN, 0, 0);
            }
            CloseHandle(mutex);
            return false;
        }
    }
    true
}

pub fn error(message: &str) {
    unsafe {
        MessageBoxW(
            null_mut(),
            wide(message).as_ptr(),
            w!("FocusEcho"),
            MB_ICONERROR,
        );
    }
}
struct Data {
    proxy: Proxy,
    time: Cell<Option<(u64, bool)>>,
    drag: Cell<Option<(i32, i32)>>,
}
pub struct Panel {
    hwnd: HWND,
    data: Box<Data>,
}
impl Panel {
    pub fn new(proxy: Proxy) -> Result<Self> {
        let data = Box::new(Data {
            proxy,
            time: Cell::new(None),
            drag: Cell::new(None),
        });
        unsafe {
            let instance = GetModuleHandleW(null());
            let class = WNDCLASSW {
                hInstance: instance,
                lpszClassName: CLASS,
                lpfnWndProc: Some(procedure),
                style: CS_DBLCLKS,
                hCursor: LoadCursorW(null_mut(), IDC_HAND),
                ..Default::default()
            };
            RegisterClassW(&class);
            let hwnd = CreateWindowExW(
                WS_EX_TOOLWINDOW | WS_EX_TOPMOST | WS_EX_NOACTIVATE,
                CLASS,
                w!("FocusEcho 倒计时"),
                WS_POPUP,
                0,
                0,
                120,
                40,
                null_mut(),
                null_mut(),
                instance,
                null(),
            );
            if hwnd.is_null() {
                return Err("无法创建悬浮倒计时。".into());
            }
            SetWindowLongPtrW(hwnd, GWLP_USERDATA, (&*data as *const Data) as isize);
            align(hwnd, true);
            Ok(Self { hwnd, data })
        }
    }
    pub fn set(&self, time: Option<(u64, bool)>) {
        let old = self.data.time.replace(time);
        if time == old {
            return;
        }
        unsafe {
            if let Some((seconds, paused)) = time {
                if old.is_none() {
                    ShowWindow(self.hwnd, SW_SHOWNOACTIVATE);
                }
                let status = if paused { "暂停" } else { "剩余" };
                SetWindowTextW(
                    self.hwnd,
                    wide(&format!("FocusEcho {status} {}", clock(seconds))).as_ptr(),
                );
                InvalidateRect(self.hwnd, null(), 0);
            } else {
                ShowWindow(self.hwnd, SW_HIDE);
            }
        }
    }
}
impl Drop for Panel {
    fn drop(&mut self) {
        unsafe {
            DestroyWindow(self.hwnd);
        }
    }
}

fn align(hwnd: HWND, reset: bool) {
    unsafe {
        let dpi = GetDpiForWindow(hwnd) as i32;
        let (w, h) = (120 * dpi / 96, 40 * dpi / 96);
        let mut area = RECT::default();
        SystemParametersInfoW(SPI_GETWORKAREA, 0, (&mut area as *mut RECT).cast(), 0);
        let flags = SWP_NOACTIVATE | if reset { 0 } else { SWP_NOMOVE };
        SetWindowPos(
            hwnd,
            HWND_TOPMOST,
            area.right - w - 18,
            area.top + 16,
            w,
            h,
            flags,
        );
        SetWindowRgn(hwnd, CreateRoundRectRgn(0, 0, w + 1, h + 1, h, h), 1);
    }
}

fn paint(hwnd: HWND, data: &Data) {
    unsafe {
        let mut ps = PAINTSTRUCT::default();
        let dc = BeginPaint(hwnd, &mut ps);
        let mut rect = RECT::default();
        GetClientRect(hwnd, &mut rect);
        let h = rect.bottom;
        let bg = CreateSolidBrush(0x512C15);
        FillRect(dc, &rect, bg);
        DeleteObject(bg);
        if let Some((s, paused)) = data.time.get() {
            let dot = CreateSolidBrush(if paused { 0x42AEFF } else { 0xF1D44F });
            let prior = SelectObject(dc, dot);
            let pen = SelectObject(dc, GetStockObject(NULL_PEN));
            Ellipse(dc, h * 3 / 8, h * 3 / 8, h * 5 / 8, h * 5 / 8);
            SelectObject(dc, pen);
            SelectObject(dc, prior);
            DeleteObject(dot);
            let font = CreateFontW(
                -h * 55 / 100,
                0,
                0,
                0,
                600,
                0,
                0,
                0,
                1,
                0,
                0,
                5,
                0,
                w!("Consolas"),
            );
            let previous = SelectObject(dc, font);
            SetTextColor(dc, 0xFFFFFF);
            SetBkMode(dc, TRANSPARENT as i32);
            rect.left = h * 2 / 3;
            rect.right -= h / 6;
            let mut label = wide(&clock(s));
            DrawTextW(
                dc,
                label.as_mut_ptr(),
                -1,
                &mut rect,
                DT_CENTER | DT_SINGLELINE | DT_VCENTER,
            );
            SelectObject(dc, previous);
            DeleteObject(font);
        }
        EndPaint(hwnd, &ps);
    }
}

unsafe extern "system" fn procedure(hwnd: HWND, msg: u32, wp: WPARAM, lp: LPARAM) -> LRESULT {
    use windows_sys::Win32::UI::Input::KeyboardAndMouse::{ReleaseCapture, SetCapture};
    unsafe {
        let p = GetWindowLongPtrW(hwnd, GWLP_USERDATA) as *const Data;
        if let Some(data) = p.as_ref() {
            match msg {
                WM_PAINT => {
                    paint(hwnd, data);
                    return 0;
                }
                WM_LBUTTONDBLCLK | REOPEN => {
                    let _ = data.proxy.send_event(if msg == REOPEN {
                        Event::Show
                    } else {
                        Event::Focus
                    });
                    return 0;
                }
                WM_MOUSEACTIVATE => return MA_NOACTIVATE as isize,
                WM_LBUTTONDOWN => {
                    data.drag
                        .set(Some((lp as i16 as i32, (lp >> 16) as i16 as i32)));
                    SetCapture(hwnd);
                    return 0;
                }
                WM_MOUSEMOVE => {
                    if let Some((x, y)) = data.drag.get() {
                        let mut cursor = POINT::default();
                        GetCursorPos(&mut cursor);
                        SetWindowPos(
                            hwnd,
                            HWND_TOPMOST,
                            cursor.x - x,
                            cursor.y - y,
                            0,
                            0,
                            SWP_NOACTIVATE | SWP_NOSIZE,
                        );
                        return 0;
                    }
                }
                WM_LBUTTONUP => {
                    data.drag.set(None);
                    ReleaseCapture();
                    return 0;
                }
                WM_CAPTURECHANGED => data.drag.set(None),
                WM_DISPLAYCHANGE => align(hwnd, true),
                WM_DPICHANGED => align(hwnd, false),
                WM_CLOSE => return 0,
                _ => {}
            }
        }
        DefWindowProcW(hwnd, msg, wp, lp)
    }
}
