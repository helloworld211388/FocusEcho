use crate::{
    app::{App, Event, Proxy},
    archive::Archive,
    model::*,
    panel,
};
use serde_json::{Value, json};
use std::{
    borrow::Cow,
    io::Cursor,
    path::{Path, PathBuf},
    time::{Duration, Instant},
};
use tao::{
    dpi::{LogicalSize, PhysicalPosition},
    event::{Event as TaoEvent, WindowEvent},
    event_loop::{ControlFlow, EventLoopBuilder},
    platform::windows::WindowBuilderExtWindows,
    window::{Icon, Window, WindowBuilder},
};
use tray_icon::{
    MouseButton, MouseButtonState, TrayIcon, TrayIconBuilder, TrayIconEvent,
    menu::{Menu, MenuEvent, MenuItem, PredefinedMenuItem},
};
use wry::{
    NewWindowResponse, WebContext, WebView, WebViewBuilder, WebViewBuilderExtWindows,
    http::Response,
};

const ENTRY: &str = "https://focusecho.localhost/index.html";
fn open(window: &Window, dir: &Path, proxy: Proxy) -> Result<WebView> {
    let mut context = WebContext::new(Some(dir.join("WebView2")));
    WebViewBuilder::new_with_web_context(&mut context)
        .with_incognito(true)
        .with_general_autofill_enabled(false)
        .with_browser_extensions_enabled(false)
        .with_browser_accelerator_keys(false)
        .with_default_context_menus(false)
        .with_hotkeys_zoom(false)
        .with_devtools(false)
        .with_https_scheme(true)
        .with_custom_protocol("focusecho".into(), |_, request| {
            let (kind, bytes): (&str, &'static [u8]) = match request.uri().path() {
                "/index.html" => (
                    "text/html; charset=utf-8",
                    include_bytes!("../../.build/ui/index.html"),
                ),
                "/main.js" => (
                    "text/javascript; charset=utf-8",
                    include_bytes!("../../.build/ui/main.js"),
                ),
                "/main.css" => (
                    "text/css; charset=utf-8",
                    include_bytes!("../../.build/ui/main.css"),
                ),
                _ => {
                    return Response::builder()
                        .status(404)
                        .body(Cow::Borrowed(&[][..]))
                        .unwrap();
                }
            };
            Response::builder()
                .header("Content-Type", kind)
                .header("Cache-Control", "no-store")
                .body(Cow::Borrowed(bytes))
                .unwrap()
        })
        .with_navigation_handler(|url| url == ENTRY)
        .with_new_window_req_handler(|_, _| NewWindowResponse::Deny)
        .with_initialization_script(include_str!("bridge.js"))
        .with_ipc_handler(move |msg| {
            if msg.uri() == ENTRY
                && let Ok(body) = serde_json::from_str(msg.body())
            {
                let _ = proxy.send_event(Event::Ipc(body));
            }
        })
        .with_url("focusecho://localhost/index.html")
        .build(window)
        .map_err(|e| format!("无法打开界面。请检查 Microsoft Edge WebView2 运行时。\n{e}"))
}

fn reply(view: &Option<WebView>, id: &str, result: Result<Value>) {
    if let Some(v) = view {
        let (value, error) = match result {
            Ok(x) => (x, String::new()),
            Err(e) => (Value::Null, e),
        };
        let _ = v.evaluate_script(&format!(
            "window.focusEchoReply?.(...{})",
            json!([id, value, error])
        ));
    }
}

fn icon_data(tinted: bool, size: u32) -> Vec<u8> {
    let bytes: &[u8] = if tinted {
        include_bytes!("../Done.ico")
    } else {
        include_bytes!("../FocusEcho.ico")
    };
    let icons = ico::IconDir::read(Cursor::new(bytes)).unwrap();
    icons
        .entries()
        .iter()
        .find(|e| e.width() == size)
        .unwrap()
        .decode()
        .unwrap()
        .rgba_data()
        .to_vec()
}
fn taskbar(tinted: bool) -> Icon {
    Icon::from_rgba(icon_data(tinted, 64), 64, 64).unwrap()
}
fn small(tinted: bool) -> tray_icon::Icon {
    tray_icon::Icon::from_rgba(icon_data(tinted, 32), 32, 32).unwrap()
}
struct Tray {
    icon: TrayIcon,
    pause: MenuItem,
    tinted: bool,
}
impl Tray {
    fn new(proxy: Proxy) -> Result<Self> {
        let menu = Menu::new();
        let pause = MenuItem::with_id("pause", "暂停", false, None);
        menu.append_items(&[
            &MenuItem::with_id("show", "打开 FocusEcho", true, None),
            &pause,
            &MenuItem::with_id("settings", "设置", true, None),
            &PredefinedMenuItem::separator(),
            &MenuItem::with_id("quit", "退出 FocusEcho", true, None),
        ])
        .map_err(|e| e.to_string())?;
        let icon = TrayIconBuilder::new()
            .with_tooltip("FocusEcho")
            .with_icon(small(false))
            .with_menu(Box::new(menu))
            .with_menu_on_left_click(false)
            .build()
            .map_err(|e| e.to_string())?;
        let tx = proxy.clone();
        MenuEvent::set_event_handler(Some(std::sync::Arc::new(move |menu: MenuEvent| {
            let _ = tx.send_event(match menu.id.0.as_str() {
                "quit" => Event::Quit,
                "pause" => Event::Pause,
                "settings" => Event::Settings,
                _ => Event::Show,
            });
        })));
        TrayIconEvent::set_event_handler(Some(move |event: TrayIconEvent| {
            if matches!(
                event,
                TrayIconEvent::Click {
                    button: MouseButton::Left,
                    button_state: MouseButtonState::Up,
                    ..
                }
            ) {
                let _ = proxy.send_event(Event::Show);
            }
        }));
        Ok(Self {
            icon,
            pause,
            tinted: false,
        })
    }
    fn tint(&mut self, window: &Window, tinted: bool) {
        if self.tinted == tinted {
            return;
        }
        self.tinted = tinted;
        let _ = self.icon.set_icon(Some(small(tinted)));
        window.set_window_icon(Some(taskbar(tinted)));
    }
    fn update(&self, time: Option<(u64, bool)>) {
        self.pause.set_enabled(time.is_some());
        self.pause.set_text(if time.is_some_and(|(_, p)| p) {
            "继续专注"
        } else {
            "暂停"
        });
        let tip = time.map_or_else(
            || "FocusEcho".to_string(),
            |(left, paused)| {
                format!(
                    "FocusEcho · {} {}",
                    if paused { "已暂停" } else { "剩余" },
                    clock(left)
                )
            },
        );
        let _ = self.icon.set_tooltip(Some(tip));
    }
}

pub fn run() -> Result<()> {
    if !panel::first_instance() {
        return Ok(());
    }
    let root =
        PathBuf::from(std::env::var_os("LOCALAPPDATA").ok_or("无法定位 Windows 用户数据目录。")?)
            .join("FocusEcho");
    let archive = Archive(root.join("Data"));
    std::fs::create_dir_all(&archive.0).map_err(|e| e.to_string())?;
    let events = EventLoopBuilder::<Event>::with_user_event().build();
    let proxy = events.create_proxy();
    let mut app = App::load(archive, Some(proxy.clone()))?;
    let window = WindowBuilder::new()
        .with_title("FocusEcho")
        .with_visible(false)
        .with_window_icon(Some(taskbar(false)))
        .with_window_classname("FocusEcho.Main")
        .with_inner_size(LogicalSize::new(990., 744.))
        .with_min_inner_size(LogicalSize::new(846., 584.))
        .build(&events)
        .map_err(|e| e.to_string())?;
    if let Some(m) = window.current_monitor() {
        let size = window.outer_size();
        let origin = m.position();
        window.set_outer_position(PhysicalPosition::new(
            origin.x + (m.size().width.saturating_sub(size.width) / 2) as i32,
            origin.y + (m.size().height.saturating_sub(size.height + 44) / 2) as i32,
        ));
    }
    let panel = panel::Panel::new(proxy.clone())?;
    let mut tray = Tray::new(proxy.clone())?;
    let mut view = Some(open(&window, &root, proxy.clone())?);
    window.set_visible(true);
    let mut ready = false;
    let mut last = None;
    let mut wake = Instant::now();
    events.run(move |event, _, control| {
        let mut quit = false;
        match event {
            TaoEvent::UserEvent(event) => match event {
                Event::Show | Event::Focus | Event::Settings => {
                    if matches!(event, Event::Focus) {
                        app.navigate("专注", None)
                    }
                    if matches!(event, Event::Settings) {
                        app.navigate("设置", None)
                    }
                    if view.is_none() {
                        match open(&window, &root, proxy.clone()) {
                            Ok(v) => view = Some(v),
                            Err(e) => panel::error(&e),
                        }
                    }
                    tray.tint(&window, false);
                    window.set_visible(true);
                    window.set_minimized(false);
                    window.set_focus();
                    if let Some(view) = &view {
                        let _ = view.focus();
                    }
                }
                Event::Quit => quit = true,
                Event::Pause => {
                    if let Err(e) = app.pause(Instant::now()) {
                        app.notice = e;
                        app.dirty = true
                    }
                }
                Event::Ipc(p) => {
                    let request = text(&p, "request");
                    if text(&p["body"], "action") == "ready" {
                        ready = true
                    }
                    match app.handle(request, &p["body"]) {
                        Ok(Some(result)) => reply(&view, request, Ok(result)),
                        Ok(None) => {}
                        Err(e) => reply(&view, request, Err(e)),
                    }
                }
                Event::Read(epoch, result) => app.reading(epoch, result),
                Event::Charge(id, c) => app.charge(id, *c),
                Event::Done(id, result) => {
                    if let Some((req, res)) = app.done(id, result) {
                        reply(&view, &req, res)
                    }
                }
                Event::Catalog(req, catalog, rows) => {
                    app.catalog = catalog;
                    reply(&view, &req, Ok(rows))
                }
            },
            TaoEvent::WindowEvent {
                event: WindowEvent::CloseRequested,
                ..
            } => {
                // Dropping the controller lets WebView2 exit while the native
                // timer and notification icon keep running.
                window.set_visible(false);
                ready = false;
                view = None;
                app.catalog = Default::default();
            }
            TaoEvent::WindowEvent {
                event: WindowEvent::Focused(true),
                ..
            } => tray.tint(&window, false),
            TaoEvent::LoopDestroyed => {
                let _ = app.checkpoint(Instant::now());
                return;
            }
            _ => {}
        }
        let now = Instant::now();
        if quit {
            if let Err(e) = app.checkpoint(now) {
                panel::error(&e)
            } else {
                view.take();
                let _ = tray.icon.set_visible(false);
                *control = ControlFlow::Exit;
                return;
            }
        }
        let running = app.active.as_ref().is_some_and(|c| c.since.is_some());
        if running && (now >= wake || app.dirty) {
            if let Err(e) = app.tick(now) {
                app.notice = e;
                app.dirty = true
            }
            let delay = app
                .active
                .as_ref()
                .map_or(1000, |c| 1000 - c.elapsed(now) % 1000);
            wake = now + Duration::from_millis(delay);
        }
        if let Some(action) = app.finished.take() {
            if action == "图标变色" {
                tray.tint(&window, true)
            }
            if action == "锁定屏幕"
                && unsafe { windows_sys::Win32::System::Shutdown::LockWorkStation() } == 0
            {
                app.notice = "未能锁屏，请按 Win + L 手动锁屏。".into();
                let _ = proxy.send_event(Event::Show);
            }
        }
        let time = app
            .active
            .as_ref()
            .map(|c| (c.left(now), c.since.is_none()));
        let changed = last != time;
        if changed {
            if time.is_some() {
                tray.tint(&window, false)
            }
            panel.set(time);
            tray.update(time);
            last = time;
        }
        if ready && let Some(v) = &view {
            if app.dirty {
                let _ = v.evaluate_script(&format!("window.focusEchoUpdate?.({})", app.snapshot()));
            } else if changed && time.is_some() {
                let _ = v.evaluate_script(&format!("window.focusEchoTick?.({})", app.timer(now)));
            }
        }
        app.dirty = false;
        *control = if time.is_some_and(|(_, paused)| !paused) {
            ControlFlow::WaitUntil(wake)
        } else {
            ControlFlow::Wait
        };
    });
}
