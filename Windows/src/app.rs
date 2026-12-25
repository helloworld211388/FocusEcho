use crate::{
    ai::{self, Answer, Image, Request, Service, Task},
    apps::{self, Catalog},
    archive::Archive,
    model::*,
    reader::{self, Reading},
    usage::{Bill, Charge},
};
use chrono::{Local, NaiveDate};
use serde_json::{Value, json};
use std::{
    collections::HashMap,
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
        mpsc,
    },
    thread,
    time::{Duration, Instant},
};
use tao::event_loop::EventLoopProxy;
use tokio::sync::oneshot;
use uuid::Uuid;

pub type Proxy = EventLoopProxy<Event>;
pub enum Event {
    Ipc(Value),
    Show,
    Focus,
    Settings,
    Quit,
    Pause,
    Read(u64, Reading),
    Charge(Uuid, Box<Charge>),
    Done(Uuid, Result<Answer>),
    Catalog(String, Catalog, Value),
}

struct Worker {
    enabled: Arc<AtomicBool>,
    send: mpsc::Sender<(u64, bool)>,
    waiting: bool,
    hwnd: isize,
    last: Instant,
}
impl Drop for Worker {
    fn drop(&mut self) {
        self.enabled.store(false, Ordering::Release)
    }
}
impl Worker {
    fn start(proxy: Proxy, epoch: u64, settings: Settings) -> Self {
        let (send, receive) = mpsc::channel();
        let enabled = Arc::new(AtomicBool::new(true));
        let live = enabled.clone();
        thread::spawn(move || {
            use windows::Win32::System::WinRT::*;
            let init = unsafe { RoInitialize(RO_INIT_MULTITHREADED) }.is_ok();
            let mut reader = reader::Reader::new();
            while let Ok((second, image)) = receive.recv() {
                if !live.load(Ordering::Acquire) {
                    break;
                }
                let result = reader.sample(&settings, second, image, &live);
                if proxy.send_event(Event::Read(epoch, result)).is_err() {
                    break;
                }
            }
            drop(reader);
            if init {
                unsafe { RoUninitialize() }
            }
        });
        Self {
            send,
            enabled,
            waiting: false,
            hwnd: 0,
            last: Instant::now() - Duration::from_secs(5),
        }
    }
}
#[derive(PartialEq)]
enum Target {
    Work(Uuid),
    Growth,
    Test(String),
}
struct Job {
    target: Target,
    question: String,
    calls: usize,
    _cancel: oneshot::Sender<()>,
}

pub struct App {
    archive: Archive,
    proxy: Option<Proxy>,
    settings: Settings,
    sessions: Vec<Session>,
    bill: Bill,
    page: String,
    draft: Value,
    selected: Option<Uuid>,
    pub active: Option<Countdown>,
    pub notice: String,
    status: String,
    visuals: bool,
    images: Vec<Image>,
    worker: Option<Worker>,
    epoch: u64,
    checkpoint_at: Instant,
    range: Option<(NaiveDate, NaiveDate)>,
    growth_chat: Vec<Chat>,
    growth_error: String,
    jobs: HashMap<Uuid, Job>,
    failures: HashMap<Uuid, String>,
    pub catalog: Catalog,
    pub finished: Option<String>,
    pub dirty: bool,
}

impl App {
    pub fn load(archive: Archive, proxy: Option<Proxy>) -> Result<Self> {
        let settings = archive.read("settings.json")?.unwrap_or_default();
        let mut notice = String::new();
        let sessions = archive.history(&mut notice)?;
        let active = archive
            .read::<Session>("active.json")?
            .filter(|w| !sessions.iter().any(|s| s.id == w.id))
            .map(|work| Countdown { work, since: None });
        if active.is_some() {
            notice = "已恢复上次的专注。可以继续计时，或提前结束并保存。".into()
        }
        let bill = match archive.read("ai-usage.json") {
            Ok(items) => Bill {
                items: items.unwrap_or_default(),
                unreadable: false,
            },
            Err(_) => {
                notice = "费用记录无法读取，已暂停记账并保留原文件。".into();
                Bill {
                    unreadable: true,
                    ..Default::default()
                }
            }
        };
        Ok(Self {
            archive,
            proxy,
            settings,
            sessions,
            bill,
            page: "专注".into(),
            draft: Value::Null,
            selected: None,
            active,
            notice,
            status: String::new(),
            visuals: false,
            images: vec![],
            worker: None,
            epoch: 0,
            checkpoint_at: Instant::now(),
            range: None,
            growth_chat: vec![],
            growth_error: String::new(),
            jobs: HashMap::new(),
            failures: HashMap::new(),
            catalog: Catalog::default(),
            finished: None,
            dirty: true,
        })
    }
    pub fn navigate(&mut self, page: &str, id: Option<Uuid>) {
        if matches!(
            page,
            "专注" | "工作记录" | "成长报告" | "我的原则" | "勋章" | "设置"
        ) {
            self.page = page.to_owned();
            self.selected = id;
            self.dirty = true;
        }
    }
    fn job(&self, target: Target) -> Option<&Job> {
        self.jobs.values().find(|j| j.target == target)
    }
    pub fn timer(&self, at: Instant) -> Value {
        let mut state = json!({"status":self.status,"remaining":0});
        if let Some(c) = &self.active {
            state["remaining"] = json!(c.left(at));
            state["active"] = json!({"goals":c.work.goals,"rules":c.work.rules,"seconds":c.work.seconds,
                "paused":c.since.is_none(),"entries":c.work.timeline.count()})
        }
        state
    }
    pub fn snapshot(&self) -> Value {
        let day = Local::now().date_naive();
        let today: Vec<_> = self.sessions.iter().filter(|s| s.day() == day).collect();
        let dest = self
            .settings
            .service()
            .and_then(|s| s.endpoint().ok())
            .and_then(|u| u.host_str().map(String::from))
            .unwrap_or_default();
        let mut state = json!({"platform":"windows","page":self.page,"settings":self.settings,
            "notice":self.notice,"todayCount":today.len(),"todaySpent":today.iter().map(|s|s.spent()).sum::<u64>(),
            "visuals":self.visuals,"service":dest,"canReview":self.settings.can_review(),"screen":true,"ax":false,
            "exclusionCount":apps::terms(&self.settings.excluded).len()});
        state
            .as_object_mut()
            .unwrap()
            .append(self.timer(Instant::now()).as_object_mut().unwrap());
        match self.page.as_str() {
            "工作记录" => {
                let fees = self.bill.totals();
                state["sessions"]=json!(self.sessions.iter().map(|s|json!({"id":s.id,"goal":s.goal(),"start":s.start,
                    "spent":s.spent(),"completed":s.completed(),"review":clip(&s.review,100),
                    "fee":fees.get(&s.id).map_or("",String::as_str),"waiting":self.job(Target::Work(s.id)).is_some()})).collect::<Vec<_>>());
                if let Some(s) = self.sessions.iter().find(|w| Some(w.id) == self.selected) {
                    state["work"] = json!(s);
                    state["pageSize"] = json!(PAGE);
                    state["calls"] = json!(self.job(Target::Work(s.id)).map_or(0, |j| j.calls));
                    state["failure"] = json!(self.failures.get(&s.id));
                    state["usage"] = self.bill.usage(Some(s.id), &[]);
                }
            }
            "勋章" => {
                state["awards"] = json!(awards(&self.sessions));
                let mut days = std::collections::BTreeSet::new();
                state["completedDays"] = json!(
                    self.sessions
                        .iter()
                        .filter(|s| s.completed() && days.insert(s.day()))
                        .map(|s| s.start)
                        .collect::<Vec<_>>()
                );
            }
            "成长报告" => {
                let job = self.job(Target::Growth);
                state["growth"] = growth(&self.sessions, self.range.unwrap_or_else(default_range));
                state["growthChat"] = json!(self.growth_chat);
                state["growthWaiting"] = json!(job.is_some());
                state["growthError"] = json!(self.growth_error);
                state["growthCalls"] = json!(job.map_or(0, |j| j.calls));
            }
            _ => {}
        }
        state
    }
    fn reset_reader(&mut self, clear_images: bool) {
        self.worker = None;
        self.epoch += 1;
        if clear_images {
            self.images.clear();
            self.visuals = false
        }
        self.status = if self.settings.record {
            "等待工作窗口"
        } else {
            "仅计时 · 屏幕记录已关闭"
        }
        .into();
    }
    pub fn checkpoint(&mut self, at: Instant) -> Result<()> {
        if let Some(c) = &mut self.active {
            self.archive.flush(&mut c.work)?;
            c.work.elapsed_ms = c.elapsed(at);
            if c.since.is_some() {
                c.since = Some(at)
            }
            self.archive.save("active.json", &c.work)?;
        }
        self.checkpoint_at = at;
        Ok(())
    }
    pub fn tick(&mut self, at: Instant) -> Result<()> {
        let Some(c) = self.active.as_ref().filter(|c| c.since.is_some()) else {
            return Ok(());
        };
        if c.left(at) == 0 {
            return self.finish(at);
        }
        let second = c.elapsed(at) / 1000;
        if self.settings.record
            && let Some(proxy) = &self.proxy
        {
            let w = self.worker.get_or_insert_with(|| {
                Worker::start(proxy.clone(), self.epoch, self.settings.clone())
            });
            let hwnd = reader::foreground();
            if !w.waiting
                && (hwnd != w.hwnd
                    || at.saturating_duration_since(w.last) >= Duration::from_millis(2500))
            {
                w.hwnd = hwnd;
                w.last = at;
                let image = self.visuals
                    && self.settings.can_review()
                    && self.images.last().is_none_or(|i| second >= i.second + 30);
                w.waiting = w.send.send((second, image)).is_ok()
            }
        }
        if at.saturating_duration_since(self.checkpoint_at) >= Duration::from_secs(15) {
            self.checkpoint_at = at;
            self.checkpoint(at)?;
        }
        Ok(())
    }
    pub fn reading(&mut self, epoch: u64, result: Reading) {
        if self.epoch != epoch {
            return;
        }
        if let Some(w) = &mut self.worker {
            w.waiting = false
        }
        if reader::foreground() != result.front {
            return;
        }
        self.status = result.status;
        if self.visuals
            && let Some(img) = result.image
        {
            if self.images.len() == 4 {
                self.images.remove(1);
            }
            self.images.push(img);
        }
        if let Some(c) = &mut self.active {
            for m in result.moments {
                c.work.timeline.append(m)
            }
        }
    }
    pub fn pause(&mut self, at: Instant) -> Result<()> {
        if let Some(c) = &mut self.active {
            if c.left(at) == 0 {
                return self.finish(at);
            }
            c.toggle(at);
            self.reset_reader(false);
            self.dirty = true;
            self.checkpoint(at)?;
        }
        Ok(())
    }
    fn finish(&mut self, at: Instant) -> Result<()> {
        let Some(c) = &mut self.active else {
            return Ok(());
        };
        c.work.elapsed_ms = c.elapsed(at);
        c.since = None;
        self.reset_reader(false);
        self.dirty = true;
        let c = self.active.as_mut().unwrap();
        self.archive.flush(&mut c.work)?;
        let mut work = c.work.clone();
        work.end = Some(now());
        self.archive.save_session(&work)?;
        self.active = None;
        if let Err(e) = self.archive.remove("active.json") {
            self.notice = e
        }
        if work.completed() {
            self.finished = Some(self.settings.finish.clone())
        }
        let id = work.id;
        self.sessions.insert(0, work);
        self.navigate("工作记录", Some(id));
        self.reset_growth();
        let images = std::mem::take(&mut self.images);
        self.visuals = false;
        if self.settings.can_review()
            && let Err(e) = self.ask(id, "", false, images)
        {
            self.failures.insert(id, e);
        }
        Ok(())
    }
    fn reset_growth(&mut self) {
        self.cancel(Target::Growth);
        self.growth_chat.clear();
        self.growth_error.clear();
    }
    fn cancel(&mut self, target: Target) {
        self.jobs.retain(|_, j| j.target != target)
    }
    fn configure(&mut self, next: Settings) -> Result<()> {
        self.archive.save("settings.json", &next)?;
        if self.settings.service() != next.service()
            || self.settings.use_history != next.use_history
            || self.settings.online != next.online
        {
            self.jobs.retain(|_, j| matches!(j.target, Target::Test(_)));
            self.reset_growth();
        }
        let reset = self.settings.service() != next.service()
            || self.settings.record != next.record
            || self.settings.multi_display != next.multi_display
            || self.settings.excluded != next.excluded
            || self.settings.excluded_folders != next.excluded_folders
            || self.settings.online != next.online;
        self.settings = next;
        if reset {
            self.reset_reader(true)
        }
        Ok(())
    }
    fn update(&mut self, id: Uuid, edit: impl FnOnce(&mut Session)) -> Result<()> {
        let current = self
            .sessions
            .iter_mut()
            .find(|s| s.id == id)
            .ok_or("找不到记录。")?;
        let mut updated = current.clone();
        edit(&mut updated);
        self.archive.save_session(&updated)?;
        *current = updated;
        self.reset_growth();
        Ok(())
    }
    fn launch(
        &mut self,
        task: Task,
        target: Target,
        question: String,
        service: Service,
        key: String,
    ) -> Result<()> {
        let proxy = self.proxy.clone().ok_or("未连接桌面应用。")?;
        let (cancel, rx) = oneshot::channel();
        let id = Uuid::new_v4();
        self.jobs.insert(
            id,
            Job {
                target,
                question,
                calls: 0,
                _cancel: cancel,
            },
        );
        thread::spawn(move || {
            let request = Request { service, key, task };
            let result=tokio::runtime::Builder::new_current_thread().enable_all().build().map_err(|e|e.to_string()).and_then(|rt|{
                rt.block_on(async{
                    tokio::select!{
                        biased;
                        _=rx=>Err("已停止。".into()),
                        answer=request.run(|c|{let _=proxy.send_event(Event::Charge(id,Box::new(c)));})=>answer
                    }
                })
            });
            let _ = proxy.send_event(Event::Done(id, result));
        });
        Ok(())
    }
    fn credentials(&self) -> Result<(Service, String)> {
        let s = self
            .settings
            .service()
            .filter(|_| self.settings.online)
            .ok_or("请先启用 AI 服务。")?;
        Ok((
            s.clone(),
            self.archive.key(s.id, s.endpoint()?.as_str(), "")?,
        ))
    }
    fn ask(&mut self, id: Uuid, q: &str, retry: bool, images: Vec<Image>) -> Result<()> {
        if self.job(Target::Work(id)).is_some() {
            return Ok(());
        }
        let (service, key) = self.credentials()?;
        if !q.is_empty() {
            self.update(id, |w| w.chat.push(Chat::new(true, clip(q, 2000))))?
        }
        let w = self
            .sessions
            .iter()
            .find(|s| s.id == id)
            .ok_or("找不到记录。")?;
        let history = if self.settings.use_history {
            ai::history(w, &self.sessions)
        } else {
            vec![]
        };
        let task = Task::Work {
            work: Box::new(w.clone()),
            chat: retry || !q.is_empty(),
            history,
            images,
            archive: self.archive.clone(),
        };
        self.failures.remove(&id);
        self.launch(task, Target::Work(id), String::new(), service, key)
    }
    fn ask_growth(&mut self, q: &str) -> Result<()> {
        if !self.settings.use_history || self.job(Target::Growth).is_some() {
            return Ok(());
        }
        let (service, key) = self.credentials()?;
        let question = if q.is_empty() {
            "这段时间有哪些习惯变化和反复遇到的效率问题？".into()
        } else {
            clip(q, 2000)
        };
        let range = self.range.unwrap_or_else(default_range);
        let mut summary = growth(&self.sessions, range);
        summary.as_object_mut().unwrap().remove("entries");
        let header = format!(
            "本期 {} 至 {}，{} 天，{} 秒，{} 次到时。问题 {question}",
            range.0, range.1, summary["days"], summary["total"], summary["completed"]
        );
        let mut rows: Vec<_> = self
            .growth_chat
            .iter()
            .rev()
            .take(6)
            .rev()
            .map(|c| format!("{} {}", if c.user { "提问" } else { "答复" }, c.text))
            .collect();
        rows.extend(
            summary["months"]
                .as_array()
                .unwrap()
                .iter()
                .map(|m| m.to_string()),
        );
        rows.extend(
            self.sessions
                .iter()
                .rev()
                .filter(|s| (range.0..=range.1).contains(&s.day()))
                .map(ai::summary),
        );
        self.growth_error.clear();
        self.launch(
            Task::Growth { header, rows },
            Target::Growth,
            question,
            service,
            key,
        )
    }
    pub fn charge(&mut self, id: Uuid, c: Charge) {
        if let Some(j) = self.jobs.get_mut(&id) {
            j.calls += 1
        }
        if !self.bill.unreadable && !self.bill.items.iter().any(|x| x.id == c.id) {
            self.bill.items.insert(0, c);
            if let Err(e) = self.archive.save("ai-usage.json", &self.bill.items) {
                self.notice = e
            }
        }
        self.dirty = true;
    }
    pub fn done(&mut self, id: Uuid, result: Result<Answer>) -> Option<(String, Result<Value>)> {
        let job = self.jobs.remove(&id)?;
        self.dirty = true;
        match job.target {
            Target::Test(key) => {
                return Some((
                    key,
                    result.map(|r| {
                        if let Answer::Test(s) = r {
                            json!(s)
                        } else {
                            Value::Null
                        }
                    }),
                ));
            }
            Target::Growth => match result {
                Ok(Answer::Chat(text)) => {
                    self.growth_chat.push(Chat::new(true, job.question));
                    self.growth_chat.push(Chat::new(false, text))
                }
                Err(e) => self.growth_error = e,
                _ => {}
            },
            Target::Work(session) => {
                let updated = result.and_then(|answer| {
                    self.update(session, |w| match answer {
                        Answer::Chat(text) => w.chat.push(Chat::new(false, text)),
                        Answer::Review(r) => r.apply(w),
                        _ => {}
                    })
                });
                if let Err(e) = updated {
                    self.failures.insert(session, e);
                }
            }
        }
        None
    }

    // None defers the reply until a worker returns (service test or application scan).
    pub fn handle(&mut self, request: &str, p: &Value) -> Result<Option<Value>> {
        let action = text(p, "action");
        let id = || Uuid::parse_str(text(p, "id")).map_err(|_| "记录标识无效。");
        let value = p["value"] == true;
        let at = Instant::now();
        let answer = |v| Ok(Some(v));
        match action {
            "ready" => {
                let mut state = self.snapshot();
                state["draft"] = self.draft.clone();
                return answer(state);
            }
            // Keep unsaved goals in memory across WebView teardown. Never write drafts to disk.
            "draft" => {
                self.draft = p["value"].clone();
                return answer(json!(true));
            }
            "notice" => self.notice.clear(),
            "navigate" => self.navigate(text(p, "page"), id().ok()),
            "start" => {
                if self.active.is_some() {
                    return Err("当前已有专注。".into());
                }
                let work = Session::new(p, &self.settings)?;
                self.archive.save("active.json", &work)?;
                self.draft = Value::Null;
                self.active = Some(Countdown {
                    work,
                    since: Some(at),
                });
                self.checkpoint_at = at;
                self.reset_reader(false);
                self.navigate("专注", None);
            }
            "pause" => self.pause(at)?,
            "finish" => self.finish(at)?,
            "visuals" => {
                self.visuals = value
                    && self.settings.can_review()
                    && self.settings.record
                    && self.active.is_none();
                if !self.visuals {
                    self.images.clear()
                }
            }
            "growthRange" => {
                let parse = |k| {
                    NaiveDate::parse_from_str(text(p, k), "%Y-%m-%d")
                        .map_err(|_| "请选择有效日期。")
                };
                let (from, through) = (parse("from")?, parse("through")?);
                if from < NaiveDate::from_ymd_opt(1970, 1, 1).unwrap()
                    || from > through
                    || through > Local::now().date_naive()
                {
                    return Err("请选择有效的起止日期。".into());
                }
                self.range = Some((from, through));
                self.reset_growth()
            }
            "askGrowth" => self.ask_growth(text(p, "question"))?,
            "cancelGrowth" => self.cancel(Target::Growth),
            "ask" => self.ask(id()?, text(p, "question"), p["retry"] == true, vec![])?,
            "stop" => self.cancel(Target::Work(id()?)),
            "moments" => {
                let id = id()?;
                let s = self
                    .sessions
                    .iter()
                    .find(|s| s.id == id)
                    .ok_or("找不到记录。")?;
                let offset = p["offset"].as_u64().ok_or("无效的页码。")? as usize;
                return answer(json!(self.archive.moments(s, Some(offset))?));
            }
            "delete" => {
                let id = id()?;
                self.cancel(Target::Work(id));
                if let Some(s) = self.sessions.iter().find(|s| s.id == id) {
                    self.archive.delete(s)?
                }
                self.sessions.retain(|s| s.id != id);
                self.selected = None;
                self.failures.remove(&id);
                self.reset_growth()
            }
            "verdict" => {
                let index = p["index"].as_u64().ok_or("找不到原则。")? as usize;
                let manual = serde_json::from_value::<Verdict>(p["value"].clone()).ok();
                self.update(id()?, |s| {
                    if let Some(j) = s.judgments.get_mut(index) {
                        j.manual = manual
                    }
                })?
            }
            "setting" | "saveRule" | "removeRule" | "saveExclusions" | "removeService"
            | "defaultService" => {
                let mut next = self.settings.clone();
                match action {
                    "setting" => match text(p, "key") {
                        "record" => next.record = value,
                        "online" => next.online = value,
                        "multiDisplay" => next.multi_display = value,
                        "useHistory" => next.use_history = value,
                        "finish"
                            if matches!(
                                text(p, "value"),
                                "锁定屏幕" | "仅结束计时" | "图标变色"
                            ) =>
                        {
                            next.finish = text(p, "value").into()
                        }
                        _ => return Err("无效的设置。".into()),
                    },
                    "saveExclusions" => {
                        next.excluded = apps::terms(text(p, "text")).join(", ");
                        next.excluded_folders = strings(p, "folders")
                    }
                    "saveRule" => next.rule(text(p, "rule"), Some(strings(p, "tags")))?,
                    "removeRule" => next.rule(text(p, "rule"), None)?,
                    _ => {
                        let id = id()?;
                        if !next.custom_services.iter().any(|s| s.id == id) {
                            return Err("找不到服务。".into());
                        }
                        if action == "defaultService" {
                            next.default_service_id = Some(id)
                        } else {
                            if next.default_service_id == Some(id) {
                                if next.custom_services.len() > 1 {
                                    return Err("请先将其他服务设为默认。".into());
                                }
                                next.default_service_id = None;
                            }
                            next.custom_services.retain(|s| s.id != id);
                            self.archive.store_key(id, "", "")?;
                        }
                    }
                }
                self.configure(next)?
            }
            "newService" => return answer(json!(Service::default())),
            "testService" | "saveService" => {
                let service = Service::parse(&p["service"])?;
                let endpoint = service.endpoint()?;
                let key = self
                    .archive
                    .key(service.id, endpoint.as_str(), text(p, "key"))?;
                if action == "testService" {
                    self.launch(
                        Task::Test,
                        Target::Test(request.into()),
                        String::new(),
                        service,
                        key,
                    )?;
                    return Ok(None);
                }
                self.archive
                    .store_key(service.id, endpoint.as_str(), &key)?;
                let mut next = self.settings.clone();
                if next.service().is_none() || p["makeDefault"] == true {
                    next.default_service_id = Some(service.id)
                }
                if let Some(s) = next.custom_services.iter_mut().find(|s| s.id == service.id) {
                    *s = service
                } else {
                    next.custom_services.push(service)
                }
                self.configure(next)?
            }
            "usage" => return answer(self.bill.usage(None, &self.sessions)),
            "folder" => {
                std::process::Command::new("explorer.exe")
                    .arg(&self.archive.0)
                    .spawn()
                    .map_err(|e| e.to_string())?;
            }
            "appIcon" => return answer(json!(self.catalog.icon(text(p, "id")))),
            "apps" if p["scan"] == true => {
                let proxy = self.proxy.clone().ok_or("未连接应用。")?;
                let request = request.to_owned();
                let p = p.clone();
                thread::spawn(move || {
                    let mut catalog = Catalog::default();
                    catalog.scan(true);
                    let rows = catalog.edit(&p);
                    let _ = proxy.send_event(Event::Catalog(request, catalog, rows));
                });
                return Ok(None);
            }
            "apps" | "pickApps" | "toggleApp" => {
                if p["refresh"] == true {
                    self.catalog.scan(false)
                }
                return answer(self.catalog.edit(p));
            }
            _ => return Err("此操作不可用。".into()),
        }
        self.dirty = true;
        answer(json!(true))
    }
}
