use crate::model::*;
use base64::{Engine, engine::general_purpose::STANDARD};
use serde_json::{Value, json};
use std::{
    collections::{BTreeMap, BTreeSet},
    path::{Path, PathBuf},
    ptr::null_mut,
};
use windows_sys::Win32::{
    Foundation::*,
    Graphics::{Dwm::*, Gdi::*},
    Storage::Xps::PrintWindow,
    System::Threading::*,
    UI::{Shell::ExtractIconExW, WindowsAndMessaging::*},
};
use winreg::{RegKey, enums::*};

pub fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain([0]).collect()
}
pub fn title(hwnd: HWND) -> String {
    let mut buf = [0u16; 1024];
    let n = unsafe { GetWindowTextW(hwnd, buf.as_mut_ptr(), buf.len() as i32) };
    String::from_utf16_lossy(&buf[..n as usize])
}
pub fn path(hwnd: HWND) -> Option<String> {
    unsafe {
        let mut pid = 0;
        GetWindowThreadProcessId(hwnd, &mut pid);
        if pid == 0 || pid == std::process::id() {
            return None;
        }
        let process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid);
        if process.is_null() {
            return None;
        }
        let mut buf = [0u16; 2048];
        let mut n = buf.len() as u32;
        let ok = QueryFullProcessImageNameW(process, 0, buf.as_mut_ptr(), &mut n);
        CloseHandle(process);
        (ok != 0).then(|| String::from_utf16_lossy(&buf[..n as usize]))
    }
}
pub fn windows() -> Vec<HWND> {
    unsafe extern "system" fn collect(hwnd: HWND, data: LPARAM) -> i32 {
        unsafe {
            let mut cloaked = 0u32;
            DwmGetWindowAttribute(
                hwnd,
                DWMWA_CLOAKED as u32,
                (&mut cloaked as *mut u32).cast(),
                4,
            );
            if IsWindowVisible(hwnd) != 0
                && IsIconic(hwnd) == 0
                && cloaked == 0
                && (GetWindowLongW(hwnd, GWL_EXSTYLE) as u32 & WS_EX_TOOLWINDOW) == 0
                && GetWindowTextLengthW(hwnd) > 0
            {
                (*(data as *mut Vec<HWND>)).push(hwnd)
            }
        }
        1
    }
    let mut hwnds = vec![];
    unsafe {
        EnumWindows(Some(collect), (&mut hwnds as *mut Vec<HWND>) as isize);
    }
    hwnds
}

// Render a specific HWND into a top-down DIB. Never copy a desktop rectangle,
// which could include excluded windows, notifications or another monitor.
fn draw(width: i32, height: i32, paint: impl FnOnce(HDC) -> bool) -> Option<Vec<u8>> {
    if width <= 0 || height <= 0 || width > 8192 || height > 8192 || width * height > 20_000_000 {
        return None;
    }
    unsafe {
        let dc = CreateCompatibleDC(null_mut());
        if dc.is_null() {
            return None;
        }
        let info = BITMAPINFO {
            bmiHeader: BITMAPINFOHEADER {
                biSize: size_of::<BITMAPINFOHEADER>() as u32,
                biWidth: width,
                biHeight: -height,
                biPlanes: 1,
                biBitCount: 32,
                ..Default::default()
            },
            ..Default::default()
        };
        let mut bits = null_mut();
        let dib = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &mut bits, null_mut(), 0);
        let mut result = None;
        if !dib.is_null() {
            let previous = SelectObject(dc, dib);
            if !bits.is_null() && paint(dc) {
                GdiFlush();
                result = Some(
                    std::slice::from_raw_parts(bits.cast::<u8>(), (width * height * 4) as usize)
                        .to_vec(),
                );
            }
            SelectObject(dc, previous);
            DeleteObject(dib);
        }
        DeleteDC(dc);
        result
    }
}
#[cfg(test)]
pub fn synthetic_text() -> Option<Vec<u8>> {
    draw(500, 110, |dc| unsafe {
        let font = CreateFontW(
            -52,
            0,
            0,
            0,
            500,
            0,
            0,
            0,
            1,
            0,
            0,
            4,
            0,
            wide("Segoe UI").as_ptr(),
        );
        let old = SelectObject(dc, font);
        PatBlt(dc, 0, 0, 500, 110, WHITENESS);
        TextOutW(dc, 16, 20, wide("FocusEcho 2026").as_ptr(), 14);
        SelectObject(dc, old);
        DeleteObject(font);
        true
    })
}
pub fn frame(hwnd: HWND) -> Option<(i32, i32, Vec<u8>)> {
    unsafe {
        let mut r = RECT::default();
        if GetWindowRect(hwnd, &mut r) == 0 || IsHungAppWindow(hwnd) != 0 {
            return None;
        }
        let (w, h) = (r.right - r.left, r.bottom - r.top);
        let pixels = draw(w, h, |dc| PrintWindow(hwnd, dc, 2) != 0)?;
        Some((w, h, pixels))
    }
}

pub fn terms(text: &str) -> Vec<String> {
    let mut seen = BTreeSet::new();
    text.split([',', '，', '\n'])
        .map(str::trim)
        .filter(|p| !p.is_empty() && seen.insert(p.to_lowercase()))
        .map(String::from)
        .collect()
}
pub fn name(path: &str) -> &str {
    Path::new(path)
        .file_stem()
        .and_then(|s| s.to_str())
        .unwrap_or(path)
}
fn matches(path: &str, term: &str) -> bool {
    let term = term.to_lowercase();
    [
        path,
        name(path),
        Path::new(path)
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or(""),
    ]
    .iter()
    .any(|s| s.to_lowercase() == term)
}
fn inside(path: &str, folders: &[String]) -> bool {
    let path = PathBuf::from(path.to_lowercase());
    folders
        .iter()
        .any(|f| !f.is_empty() && path.starts_with(f.to_lowercase()))
}
pub fn excluded(path: &str, s: &Settings) -> bool {
    inside(path, &s.excluded_folders) || terms(&s.excluded).iter().any(|t| matches(path, t))
}

#[derive(Default)]
pub struct Catalog {
    paths: BTreeMap<String, String>,
    running: BTreeSet<String>,
}
impl Catalog {
    pub fn scan(&mut self, installed: bool) {
        if installed {
            self.paths.clear();
            for hive in [HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE] {
                let Ok(apps) = RegKey::predef(hive)
                    .open_subkey(r"Software\Microsoft\Windows\CurrentVersion\App Paths")
                else {
                    continue;
                };
                for key in apps.enum_keys().flatten() {
                    if let Ok(path) = apps
                        .open_subkey(key)
                        .and_then(|k| k.get_value::<String, _>(""))
                    {
                        let p = path.trim_matches('"');
                        if p.to_lowercase().ends_with(".exe")
                            && !p.starts_with(r"\\")
                            && Path::new(p).is_file()
                        {
                            self.paths.insert(p.to_lowercase(), p.into());
                        }
                    }
                }
            }
        }
        self.running.clear();
        for p in windows().into_iter().filter_map(path) {
            self.running.insert(p.to_lowercase());
            self.paths.insert(p.to_lowercase(), p);
        }
    }
    pub fn icon(&self, id: &str) -> String {
        let Some(path) = self.paths.get(id) else {
            return String::new();
        };
        let mut icon = null_mut();
        unsafe {
            if ExtractIconExW(wide(path).as_ptr(), 0, &mut icon, null_mut(), 1) != 1
                || icon.is_null()
            {
                return String::new();
            }
            let bgra = draw(32, 32, |dc| {
                DrawIconEx(dc, 0, 0, icon, 32, 32, 0, null_mut(), DI_NORMAL) != 0
            });
            DestroyIcon(icon);
            if let Some(mut pixels) = bgra {
                for c in pixels.as_chunks_mut::<4>().0 {
                    c.swap(0, 2)
                }
                let mut buf = vec![];
                let mut encoder = png::Encoder::new(&mut buf, 32, 32);
                encoder.set_color(png::ColorType::Rgba);
                if encoder
                    .write_header()
                    .and_then(|mut w| w.write_image_data(&pixels))
                    .is_ok()
                {
                    return format!("data:image/png;base64,{}", STANDARD.encode(buf));
                }
            }
        }
        String::new()
    }
    pub fn edit(&mut self, p: &Value) -> Value {
        let action = text(p, "action");
        let mut folders = strings(p, "folders");
        let mut rules = terms(text(p, "text"));
        if action == "pickApps" {
            let dialog = rfd::FileDialog::new();
            if p["folder"] == true {
                let Some(items) = dialog.pick_folders() else {
                    return Value::Null;
                };
                for item in items {
                    let s = item.to_string_lossy().to_string();
                    if !folders.contains(&s) {
                        folders.push(s)
                    }
                }
            } else {
                let Some(items) = dialog.add_filter("应用程序", &["exe"]).pick_files() else {
                    return Value::Null;
                };
                for item in items {
                    let path = item.to_string_lossy().to_string();
                    if !rules.iter().any(|r| matches(&path, r)) {
                        rules.push(name(&path).into())
                    }
                    self.paths.insert(path.to_lowercase(), path);
                }
            }
        }
        if action == "toggleApp" {
            let id = text(p, "id");
            let path = self.paths.get(id).map_or(id, |s| s.as_str());
            rules.retain(|r| !matches(path, r));
            if p["value"] == true {
                rules.push(name(path).to_owned())
            }
        }
        let mut rows = vec![];
        for (id, path) in &self.paths {
            rows.push(json!({"id":id,"name":name(path),"bundle":path,"filename":format!("{}.exe",name(path)),
                "running":self.running.contains(id),"selected":rules.iter().any(|r|matches(path,r)),"inFolder":inside(path,&folders)}))
        }
        for term in &rules {
            if !self.paths.values().any(|path| matches(path, term)) {
                rows.push(json!({"id":term,"name":term,"bundle":"","filename":"","selected":true,"running":false,"inFolder":false}))
            }
        }
        rows.sort_by_key(|r| {
            (
                !r["running"].as_bool().unwrap_or(false),
                text(r, "name").to_lowercase(),
            )
        });
        json!({"rows":rows,"text":rules.join(", "),"folders":folders})
    }
}
