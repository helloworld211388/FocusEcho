use crate::ai::Service;
use chrono::{Datelike, Local, Months, NaiveDate, TimeZone};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{
    collections::{BTreeMap, BTreeSet},
    time::Instant,
};
use uuid::Uuid;

pub type Result<T> = std::result::Result<T, String>;
pub const PAGE: usize = 120;
pub fn now() -> i64 {
    Local::now().timestamp_millis()
}
pub fn clock(s: u64) -> String {
    format!("{:02}:{:02}", s / 60, s % 60)
}
pub fn clip(text: &str, length: usize) -> String {
    text.chars().take(length).collect()
}
pub fn text<'a>(p: &'a Value, key: &str) -> &'a str {
    p[key].as_str().unwrap_or("").trim()
}
pub fn strings(p: &Value, key: &str) -> Vec<String> {
    p[key]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(String::from)
        .collect()
}
pub fn date(ms: i64) -> chrono::DateTime<Local> {
    Local.timestamp_millis_opt(ms).single().unwrap_or_default()
}

#[derive(Clone, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Settings {
    pub finish: String,
    pub record: bool,
    pub multi_display: bool,
    pub online: bool,
    pub use_history: bool,
    pub rules: Vec<String>,
    pub rule_tags: BTreeMap<String, Vec<String>>,
    pub custom_services: Vec<Service>,
    #[serde(rename = "defaultServiceID")]
    pub default_service_id: Option<Uuid>,
    pub excluded: String,
    pub excluded_folders: Vec<String>,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            finish: "仅结束计时".into(),
            record: false,
            multi_display: false,
            online: true,
            use_history: true,
            rules: vec![],
            rule_tags: BTreeMap::new(),
            custom_services: vec![],
            default_service_id: None,
            excluded: "微信, WeChat, Weixin, QQ, Outlook, olk, Mail, 邮件, 1Password, Bitwarden, KeePass, KeePassXC, 密码".into(),
            excluded_folders: vec![],
        }
    }
}

impl Settings {
    pub fn service(&self) -> Option<&Service> {
        self.custom_services
            .iter()
            .find(|s| Some(s.id) == self.default_service_id)
    }
    pub fn can_review(&self) -> bool {
        self.online && self.service().is_some()
    }
    pub fn rule(&mut self, name: &str, tags: Option<Vec<String>>) -> Result<()> {
        if name.is_empty() {
            return Err("请填写原则。".into());
        }
        let known: BTreeMap<_, _> = self
            .rule_tags
            .values()
            .flatten()
            .map(|t| (t.to_lowercase(), t.clone()))
            .collect();
        self.rule_tags.remove(name);
        if let Some(tags) = tags {
            if !self.rules.iter().any(|r| r == name) {
                self.rules.push(name.into());
            }
            let mut used = BTreeSet::new();
            let labels: Vec<_> = tags
                .into_iter()
                .filter(|t| used.insert(t.to_lowercase()))
                .map(|t| known.get(&t.to_lowercase()).cloned().unwrap_or(t))
                .collect();
            if !labels.is_empty() {
                self.rule_tags.insert(name.into(), labels);
            }
        } else {
            self.rules.retain(|r| r != name);
        }
        Ok(())
    }
}

#[derive(Clone, Copy, Default, Serialize, Deserialize, PartialEq, Debug)]
#[serde(rename_all = "lowercase")]
pub enum Verdict {
    Kept,
    Missed,
    #[default]
    Unknown,
}

#[derive(Default, Clone, Serialize, Deserialize)]
pub struct Judgment {
    pub result: Verdict,
    pub reason: String,
    pub manual: Option<Verdict>,
}
impl Judgment {
    pub fn effective(&self) -> Verdict {
        self.manual.unwrap_or(self.result)
    }
}

#[derive(Clone, Serialize, Deserialize)]
pub struct Chat {
    pub id: Uuid,
    pub user: bool,
    pub text: String,
}
impl Chat {
    pub fn new(user: bool, text: String) -> Self {
        Self {
            id: Uuid::new_v4(),
            user,
            text,
        }
    }
}

#[derive(Clone, Serialize, Deserialize)]
pub struct Moment {
    pub id: Uuid,
    pub second: u64,
    pub app: String,
    pub window: String,
    pub excerpt: String,
    pub source: String,
    pub display: String,
    pub ambient: bool,
}

#[derive(Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Timeline {
    pub archived_count: usize,
    pub text_readings: usize,
    pub switches: Option<u32>,
    pub last_app: Option<String>,
    pub entries: Vec<Moment>,
}

impl Timeline {
    pub fn count(&self) -> usize {
        self.archived_count + self.entries.len()
    }
    pub fn append(&mut self, m: Moment) {
        let last = self
            .entries
            .iter()
            .rev()
            .find(|p| p.ambient == m.ambient && (!m.ambient || m.display == p.display));
        if last.is_some_and(|p| {
            p.app == m.app
                && p.window == m.window
                && p.display == m.display
                && (m.excerpt.is_empty() || p.excerpt == m.excerpt)
        }) {
            return;
        }
        if !m.ambient {
            let changed = self.last_app.as_ref().is_some_and(|a| a != &m.app);
            *self.switches.get_or_insert(0) += changed as u32;
            self.last_app = Some(m.app.clone());
        }
        self.text_readings += usize::from(!m.excerpt.is_empty());
        self.entries.push(m);
    }
}

#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Session {
    pub id: Uuid,
    pub start: i64,
    pub end: Option<i64>,
    pub seconds: u64,
    pub elapsed_ms: u64,
    pub goals: Vec<String>,
    pub rules: Vec<String>,
    pub judgments: Vec<Judgment>,
    pub timeline: Timeline,
    pub review: String,
    pub memory: String,
    pub chat: Vec<Chat>,
}
impl Session {
    pub fn new(p: &Value, settings: &Settings) -> Result<Self> {
        let goals = strings(p, "goals");
        let minutes = text(p, "minutes").parse::<u64>().unwrap_or(0);
        if goals.is_empty() || !(1..=480).contains(&minutes) {
            return Err("请填写目标和 1 至 480 分钟的时长。".into());
        }
        let chosen = strings(p, "selectedRules");
        let rules: Vec<_> = settings
            .rules
            .iter()
            .filter(|r| chosen.contains(r))
            .cloned()
            .collect();
        Ok(Self {
            id: Uuid::new_v4(),
            start: now(),
            end: None,
            seconds: minutes * 60,
            elapsed_ms: 0,
            goals,
            judgments: vec![Judgment::default(); rules.len()],
            rules,
            timeline: Timeline::default(),
            review: String::new(),
            memory: String::new(),
            chat: vec![],
        })
    }
    pub fn goal(&self) -> String {
        self.goals.join(" · ")
    }
    pub fn day(&self) -> NaiveDate {
        date(self.start).date_naive()
    }
    pub fn spent(&self) -> u64 {
        self.elapsed_ms / 1000
    }
    pub fn completed(&self) -> bool {
        self.end.is_some() && self.spent() == self.seconds
    }
}

// Only elapsed time goes on disk. Restoring a draft must never run a finish action.
pub struct Countdown {
    pub work: Session,
    pub since: Option<Instant>,
}
impl Countdown {
    pub fn elapsed(&self, at: Instant) -> u64 {
        (self.work.elapsed_ms
            + self
                .since
                .map_or(0, |t| at.saturating_duration_since(t).as_millis() as u64))
        .min(self.work.seconds * 1000)
    }
    pub fn left(&self, at: Instant) -> u64 {
        self.work.seconds - self.elapsed(at) / 1000
    }
    pub fn toggle(&mut self, at: Instant) {
        self.work.elapsed_ms = self.elapsed(at);
        self.since = self.since.is_none().then_some(at);
    }
}

pub fn awards(history: &[Session]) -> [u64; 4] {
    let mut dates = BTreeSet::new();
    let (mut total, mut faithful) = (0, 0);
    for w in history.iter().filter(|w| w.completed()) {
        dates.insert(w.day());
        total += w.spent();
        if !w.rules.is_empty() && w.judgments.iter().all(|j| j.effective() == Verdict::Kept) {
            faithful += 1
        }
    }
    let (mut longest, mut streak, mut next) = (0, 0, None);
    for d in &dates {
        streak = if Some(*d) == next { streak + 1 } else { 1 };
        longest = longest.max(streak);
        next = d.succ_opt();
    }
    [dates.len() as u64, total / 60, longest, faithful]
}

#[derive(Default, Serialize)]
struct Stats {
    name: String,
    kept: usize,
    missed: usize,
    unknown: usize,
}
#[derive(Default, Serialize)]
struct Month {
    name: String,
    count: usize,
    completed: usize,
    total: u64,
    switches: u64,
    observed: usize,
    rules: BTreeMap<String, Stats>,
}
pub fn default_range() -> (NaiveDate, NaiveDate) {
    let today = Local::now().date_naive();
    (today.succ_opt().unwrap() - Months::new(6), today)
}
pub fn growth(history: &[Session], (from, through): (NaiveDate, NaiveDate)) -> Value {
    let mut months = BTreeMap::new();
    let mut d = from.with_day(1).unwrap();
    while d <= through {
        let name = d.format("%Y-%m").to_string();
        months.insert(
            name.clone(),
            Month {
                name,
                ..Default::default()
            },
        );
        d = d + Months::new(1);
    }
    let mut rules = BTreeMap::new();
    let mut entries = vec![];
    let mut days = BTreeSet::new();
    let (mut total, mut completed) = (0, 0);
    for w in history
        .iter()
        .rev()
        .filter(|s| s.end.is_some() && (from..=through).contains(&s.day()))
    {
        let time = date(w.start);
        days.insert(w.day());
        total += w.spent();
        completed += usize::from(w.completed());
        let m = months.get_mut(&time.format("%Y-%m").to_string()).unwrap();
        m.total += w.spent();
        m.count += 1;
        m.completed += usize::from(w.completed());
        if let Some(n) = w.timeline.switches {
            m.observed += 1;
            m.switches += n as u64
        }
        for (name, j) in w.rules.iter().zip(&w.judgments) {
            for map in [&mut rules, &mut m.rules] {
                let s = map.entry(name.clone()).or_insert_with(|| Stats {
                    name: name.clone(),
                    ..Default::default()
                });
                match j.effective() {
                    Verdict::Kept => s.kept += 1,
                    Verdict::Missed => s.missed += 1,
                    Verdict::Unknown => s.unknown += 1,
                }
            }
        }
        entries.push(
            json!({"date":time.format("%Y-%m-%d %H:%M").to_string(),"id":w.id,"goal":w.goal(),
            "spent":w.spent(),"completed":w.completed()}),
        );
    }
    json!({"from":from,"through":through,"days":days.len(),"total":total,"completed":completed,
        "rules":rules.values().collect::<Vec<_>>(),"months":months.values().collect::<Vec<_>>(),"entries":entries})
}
