use crate::{ai::Image, apps, model::*};
use regex::Regex;
use std::{
    collections::{HashMap, HashSet},
    sync::{
        LazyLock,
        atomic::{AtomicBool, Ordering},
    },
};
use uuid::Uuid;
use windows::{
    Graphics::Imaging::{BitmapPixelFormat, SoftwareBitmap},
    Media::Ocr::OcrEngine,
    Storage::Streams::DataWriter,
};
use windows_sys::Win32::{
    Foundation::HWND,
    Graphics::Gdi::*,
    System::SystemInformation::GetTickCount,
    UI::{Input::KeyboardAndMouse::*, WindowsAndMessaging::*},
};

static SECRETS: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(
    r#"(?i)\b(?:sk[-_]|gh[pousr]_|github_pat_|xox[baprs]-)[a-z0-9_-]{8,}|(?:bearer|authorization|password|passwd|secret|token|api[-_ ]?key|验证码|密码)\s*["']?\s*[:=：]?\s*\S+|https?://[^\s/]+@\S+|[?#][a-z0-9_.-]+=\S+|[a-z0-9_+/=-]{36,}|[\w.+-]+@[\w.-]+\.[a-z]{2,}"#).unwrap()
});
pub fn clean(s: &str) -> String {
    SECRETS.replace_all(s, "•••").into_owned()
}
fn private(s: &str) -> bool {
    let name = s.to_lowercase();
    [
        "incognito",
        "inprivate",
        "private browsing",
        "无痕",
        "隐私浏览",
        "隐身模式",
        "private window",
        "密码",
        "password",
        "windows security",
        "windows 安全中心",
    ]
    .iter()
    .any(|s| name.contains(s))
}
pub fn foreground() -> isize {
    unsafe { GetForegroundWindow() as isize }
}
fn idle() -> bool {
    unsafe {
        let mut info = LASTINPUTINFO {
            cbSize: size_of::<LASTINPUTINFO>() as u32,
            ..Default::default()
        };
        if GetLastInputInfo(&mut info) == 0 || GetTickCount().wrapping_sub(info.dwTime) >= 180_000 {
            return true;
        }
        let mut gui = GUITHREADINFO {
            cbSize: size_of::<GUITHREADINFO>() as u32,
            ..Default::default()
        };
        if GetGUIThreadInfo(0, &mut gui) != 0 && !gui.hwndFocus.is_null() {
            let mut class = [0u16; 96];
            let n = GetClassNameW(gui.hwndFocus, class.as_mut_ptr(), class.len() as i32);
            if String::from_utf16_lossy(&class[..n as usize])
                .to_lowercase()
                .contains("edit")
                && GetWindowLongW(gui.hwndFocus, GWL_STYLE) & ES_PASSWORD != 0
            {
                return true;
            }
        }
        false
    }
}

fn ocr(engine: &OcrEngine, w: i32, h: i32, pixels: &[u8]) -> windows::core::Result<Vec<String>> {
    let writer = DataWriter::new()?;
    writer.WriteBytes(pixels)?;
    let image = SoftwareBitmap::CreateCopyFromBuffer(
        &writer.DetachBuffer()?,
        BitmapPixelFormat::Bgra8,
        w,
        h,
    )?;
    let result = engine.RecognizeAsync(&image)?.join()?;
    let mut lines = vec![];
    for line in result.Lines()? {
        let s = clean(line.Text()?.to_string_lossy().trim());
        if s.chars().count() > 1 && s.chars().any(char::is_alphabetic) {
            lines.push(s)
        }
    }
    Ok(lines)
}

fn jpeg(w: i32, h: i32, pixels: &[u8]) -> Option<Vec<u8>> {
    let scale = (w.max(h) as f64 / 1000.).max(1.);
    let (width, height) = ((w as f64 / scale) as usize, (h as f64 / scale) as usize);
    let mut rgb = Vec::with_capacity(width * height * 3);
    for y in 0..height {
        for x in 0..width {
            let i = (y * h as usize / height * w as usize + x * w as usize / width) * 4;
            rgb.extend_from_slice(&[pixels[i + 2], pixels[i + 1], pixels[i]]);
        }
    }
    let mut data = vec![];
    jpeg_encoder::Encoder::new(&mut data, 68)
        .encode(
            &rgb,
            width as u16,
            height as u16,
            jpeg_encoder::ColorType::Rgb,
        )
        .ok()?;
    Some(data)
}

#[derive(Default)]
struct Delta {
    window: String,
    lines: HashSet<String>,
    gray: Vec<u8>,
    last: u64,
}
impl Delta {
    fn changed(&mut self, key: &str, pixels: &[u8], second: u64) -> bool {
        let sample: Vec<_> = pixels
            .as_chunks::<4>()
            .0
            .iter()
            .step_by((pixels.len() / 4 / 16000).max(1))
            .map(|p| p[1])
            .collect();
        let changes = sample
            .iter()
            .zip(&self.gray)
            .filter(|(x, y)| x.abs_diff(**y) > 9)
            .take(20)
            .count();
        if key == self.window
            && sample.len() == self.gray.len()
            && changes < 20
            && second.saturating_sub(self.last) < 24
        {
            return false;
        }
        if key != self.window {
            self.lines.clear()
        }
        self.window = key.to_owned();
        self.gray = sample;
        self.last = second;
        true
    }
    fn excerpt(&mut self, lines: Vec<String>) -> String {
        let mut next = HashSet::new();
        let mut fresh = vec![];
        for s in lines {
            if next.insert(s.clone()) && !self.lines.contains(&s) {
                fresh.push(clip(&s, 130))
            }
        }
        self.lines = next;
        let excerpt = fresh.join(" · ");
        if excerpt.chars().count() <= 320 {
            return excerpt;
        }
        let tail: String = excerpt
            .chars()
            .rev()
            .take(150)
            .collect::<Vec<_>>()
            .into_iter()
            .rev()
            .collect();
        format!("{} … {tail}", clip(&excerpt, 160))
    }
}

pub struct Reading {
    pub front: isize,
    pub moments: Vec<Moment>,
    pub status: String,
    pub image: Option<Image>,
}
#[derive(Default)]
pub struct Reader {
    engine: Option<OcrEngine>,
    displays: HashMap<isize, Delta>,
}
impl Reader {
    pub fn new() -> Self {
        Self {
            engine: OcrEngine::TryCreateFromUserProfileLanguages().ok(),
            ..Default::default()
        }
    }
    pub fn sample(
        &mut self,
        settings: &Settings,
        second: u64,
        want_image: bool,
        enabled: &AtomicBool,
    ) -> Reading {
        let front = foreground();
        let mut result = Reading {
            front,
            status: "等待工作窗口 · 空闲和排除项不记录".into(),
            moments: vec![],
            image: None,
        };
        if front == 0 || idle() {
            return result;
        }
        let mut targets = vec![front as HWND];
        if settings.multi_display {
            let mut seen = HashSet::new();
            seen.insert(unsafe { MonitorFromWindow(front as HWND, MONITOR_DEFAULTTONEAREST) });
            for hwnd in apps::windows() {
                let monitor = unsafe { MonitorFromWindow(hwnd, MONITOR_DEFAULTTONULL) };
                // Choose the top window BEFORE filtering. Never look behind an excluded app.
                if !monitor.is_null() && seen.insert(monitor) {
                    targets.push(hwnd)
                }
            }
        }
        for (index, hwnd) in targets.into_iter().enumerate() {
            if !enabled.load(Ordering::Acquire) || foreground() != front {
                break;
            }
            let ambient = index > 0;
            let title = apps::title(hwnd);
            let path = apps::path(hwnd);
            if title.is_empty()
                || private(&title)
                || path.as_ref().is_none_or(|p| apps::excluded(p, settings))
            {
                if !ambient {
                    break;
                }
                continue;
            }
            let path = path.unwrap();
            let name = apps::name(&path);
            if matches!(
                name.to_ascii_lowercase().as_str(),
                "lockapp"
                    | "logonui"
                    | "credentialuibroker"
                    | "applicationframehost"
                    | "shellexperiencehost"
            ) {
                if !ambient {
                    break;
                }
                continue;
            }
            let monitor = unsafe { MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST) };
            let mut info = MONITORINFOEXW::default();
            info.monitorInfo.cbSize = size_of::<MONITORINFOEXW>() as u32;
            unsafe {
                GetMonitorInfoW(monitor, &mut info.monitorInfo);
            }
            let display = if settings.multi_display {
                let label = String::from_utf16_lossy(&info.szDevice);
                format!(
                    "屏幕 {}",
                    label
                        .trim_end_matches('\0')
                        .trim_start_matches(r"\\.\DISPLAY")
                )
            } else {
                String::new()
            };
            let mut excerpt = String::new();
            if let Some((w, h, pixels)) = apps::frame(hwnd) {
                if !enabled.load(Ordering::Acquire)
                    || foreground() != front
                    || apps::title(hwnd) != title
                    || apps::path(hwnd).as_ref() != Some(&path)
                {
                    continue;
                }
                let delta = self.displays.entry(monitor as isize).or_default();
                if delta.changed(&format!("{hwnd:?} {title}"), &pixels, second)
                    && let Some(engine) = self.engine.as_ref()
                    && let Ok(lines) = ocr(engine, w, h, &pixels)
                {
                    excerpt = delta.excerpt(lines)
                }
                if !ambient
                    && want_image
                    && let Some(jpeg) = jpeg(w, h, &pixels)
                {
                    result.image = Some(Image { second, jpeg })
                }
            }
            if !ambient {
                result.status = if self.engine.is_none() {
                    "未找到 Windows OCR 语言包 · 仅记录窗口标题".into()
                } else {
                    format!("本机识别 · {name}")
                };
            }
            result.moments.push(Moment {
                id: Uuid::new_v4(),
                second,
                app: clean(name),
                window: clip(&clean(&title), 110),
                source: if excerpt.is_empty() {
                    "窗口标题"
                } else {
                    "Windows OCR"
                }
                .into(),
                excerpt,
                display,
                ambient,
            });
        }
        result
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn masks_and_deduplicates() {
        assert_eq!(
            clean("邮箱 user@example.org  密码: abc123"),
            "邮箱 •••  •••"
        );
        assert!(private("InPrivate – Edge"));
        let mut d = Delta::default();
        assert_eq!(d.excerpt(vec!["工作".into(), "工作".into()]), "工作");
        assert_eq!(d.excerpt(vec!["工作".into(), "完成".into()]), "完成");
    }
    #[test]
    fn synthetic_ocr() {
        unsafe {
            windows::Win32::System::WinRT::RoInitialize(
                windows::Win32::System::WinRT::RO_INIT_MULTITHREADED,
            )
            .unwrap()
        }
        let Some(engine) = Reader::new().engine else {
            println!("OCR language unavailable");
            return;
        };
        let pixels = crate::apps::synthetic_text().unwrap();
        let lines = ocr(&engine, 500, 110, &pixels).unwrap();
        println!("Windows OCR: {lines:?}");
        assert!(lines.iter().any(|s| s.to_lowercase().contains("focus")));
    }
}
