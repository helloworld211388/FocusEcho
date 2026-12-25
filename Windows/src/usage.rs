use crate::{ai::Service, model::*};
use chrono::{Datelike, Local};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::collections::BTreeMap;
use uuid::Uuid;

#[derive(Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase")]
pub struct Rates {
    pub input: f64,
    pub output: f64,
    pub cached: Option<f64>,
    pub write: Option<f64>,
    pub short_write: Option<f64>,
    pub long_write: Option<f64>,
}
#[derive(Clone, Serialize, Deserialize, PartialEq)]
pub struct Tier {
    pub threshold: u64,
    pub rates: Rates,
}

fn dollars(cost: f64) -> String {
    if cost > 0. && cost < 0.000001 {
        return "<$0.000001".into();
    }
    let mut s = format!("${:.6}", cost);
    while s.ends_with('0') && s.len() - s.find('.').unwrap_or(0) > 3 {
        s.pop();
    }
    s
}

#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Tokens {
    input: u64,
    output: u64,
    cached: u64,
    short_writes: u64,
    long_writes: u64,
    untimed_writes: u64,
    read_reported: bool,
    write_reported: bool,
}
impl Tokens {
    fn parse(u: &Value) -> Option<Self> {
        let input = u["input_tokens"].as_u64().or(u["prompt_tokens"].as_u64())?;
        let output = u["output_tokens"]
            .as_u64()
            .or(u["completion_tokens"].as_u64())?;
        let details = u
            .get("input_tokens_details")
            .unwrap_or(&u["prompt_tokens_details"]);
        let writes = &details["cache_write_tokens_details"];
        let read = details["cached_tokens"]
            .as_u64()
            .or(u["prompt_cache_hit_tokens"].as_u64());
        let sum = details["cache_write_tokens"]
            .as_u64()
            .or(u["cache_write_tokens"].as_u64());
        let short = writes["ttl_30m_tokens"].as_u64();
        let long = writes["ttl_12h_tokens"].as_u64();
        let known = short.unwrap_or(0).checked_add(long.unwrap_or(0))?;
        let total = sum.unwrap_or(known);
        if total < known
            || read.unwrap_or(0).checked_add(total)? > input
            || (short.is_some() && long.is_some() && known != total)
        {
            return None;
        }
        Some(Self {
            input,
            output,
            cached: read.unwrap_or(0),
            short_writes: short.unwrap_or(0),
            long_writes: long.unwrap_or(0),
            untimed_writes: total - known,
            read_reported: read.is_some(),
            write_reported: sum.is_some() || short.is_some() || long.is_some(),
        })
    }
    fn written(&self) -> u64 {
        self.short_writes + self.long_writes + self.untimed_writes
    }
    fn ordinary(&self) -> u64 {
        self.input - self.cached - self.written()
    }
    fn summary(&self) -> String {
        fn status(n: u64, reported: bool) -> String {
            if n > 0 {
                format!("{n} tokens")
            } else if reported {
                "未触发".into()
            } else {
                "服务未报告".into()
            }
        }
        format!(
            "缓存读取 {} · 缓存写入 {}",
            status(self.cached, self.read_reported),
            status(self.written(), self.write_reported)
        )
    }
    fn cost(&self, s: &Service, tier: &str) -> Result<f64> {
        if !matches!(tier, "" | "default" | "standard" | "auto") {
            return Err("未配置此服务等级的单价".into());
        }
        let r = s
            .long_context
            .as_ref()
            .filter(|t| self.input > t.threshold)
            .map(|t| &t.rates)
            .or(s.rates.as_ref())
            .ok_or("未设置单价")?;
        if self.cached > 0 && r.cached.is_none() {
            return Err("缺少缓存读取单价".into());
        }
        let writes = if let Some(rate) = r.write {
            rate * self.written() as f64
        } else {
            if self.untimed_writes > 0 {
                return Err("缺少统一写入单价或服务未报告写入时长".into());
            }
            if self.short_writes > 0 && r.short_write.is_none() {
                return Err("缺少 30 分钟写入单价".into());
            }
            if self.long_writes > 0 && r.long_write.is_none() {
                return Err("缺少 12 小时写入单价".into());
            }
            r.short_write.unwrap_or(0.) * self.short_writes as f64
                + r.long_write.unwrap_or(0.) * self.long_writes as f64
        };
        Ok((writes
            + r.input * self.ordinary() as f64
            + r.output * self.output as f64
            + r.cached.unwrap_or(0.) * self.cached as f64)
            / 1e6)
    }
}

#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Charge {
    pub id: String,
    #[serde(rename = "sessionID")]
    pub session_id: Option<Uuid>,
    service_name: String,
    model: String,
    kind_label: String,
    date: i64,
    tokens: Option<Tokens>,
    usd: Option<f64>,
    price_note: Option<String>,
}
impl Charge {
    pub fn new(json: &Value, service: &Service, session_id: Option<Uuid>, kind: &str) -> Self {
        let mut id = text(json, "id").to_string();
        if id.is_empty() {
            id = Uuid::new_v4().to_string()
        }
        let tokens = Tokens::parse(&json["usage"]);
        let price = tokens
            .as_ref()
            .ok_or("服务未报告完整用量".into())
            .and_then(|t| t.cost(service, text(json, "service_tier")));
        Self {
            id: format!("{}/{id}", service.id),
            session_id,
            service_name: service.name.clone(),
            model: json["model"].as_str().unwrap_or(&service.model).into(),
            kind_label: kind.into(),
            date: now(),
            tokens,
            usd: price.clone().ok(),
            price_note: price.err(),
        }
    }
    fn row(&self) -> Value {
        let mut row = json!(self);
        row["amount"] = json!(self.usd.map(dollars));
        row["cacheSummary"] = json!(
            self.tokens
                .as_ref()
                .map_or_else(|| "缓存读取和写入 服务未报告".into(), Tokens::summary)
        );
        row["ordinary"] = json!(self.tokens.as_ref().map(Tokens::ordinary));
        row
    }
    pub fn test_message(&self) -> String {
        let note = self
            .usd
            .map(|v| format!("本次测试预估 {}", dollars(v)))
            .or(self.price_note.clone())
            .unwrap_or_default();
        format!("连接成功 · {note}\n{}", text(&self.row(), "cacheSummary"))
    }
}

#[derive(Default)]
pub struct Bill {
    pub items: Vec<Charge>,
    pub unreadable: bool,
}
impl Bill {
    pub fn totals(&self) -> BTreeMap<Uuid, String> {
        let mut fees = BTreeMap::new();
        for c in &self.items {
            if let (Some(id), Some(usd)) = (c.session_id, c.usd) {
                *fees.entry(id).or_insert(0.) += usd
            }
        }
        fees.into_iter().map(|(id, v)| (id, dollars(v))).collect()
    }
    pub fn usage(&self, session: Option<Uuid>, sessions: &[Session]) -> Value {
        let items: Vec<_> = self
            .items
            .iter()
            .filter(|c| session.is_none() || session == c.session_id)
            .collect();
        let today = Local::now().date_naive();
        let periods:Vec<_>=["今天","本月","累计"].iter().map(|name|{
            let group:Vec<_>=items.iter().filter(|c|{
                let day=date(c.date).date_naive();
                match *name {"今天"=>day==today,"本月"=>day.year()==today.year()&&day.month()==today.month(),_=>true}
            }).collect();
            let priced:Vec<_>=group.iter().filter_map(|c|c.usd).collect();
            json!({"name":name,"ids":group.iter().map(|c|&c.id).collect::<Vec<_>>(),
                "unpriced":group.len()-priced.len(),"total":if priced.is_empty(){String::new()}else{dollars(priced.iter().sum())}})
        }).collect();
        json!({"readable":!self.unreadable,"periods":periods,"items":items.iter().map(|c|c.row()).collect::<Vec<_>>(),
            "reviews":sessions.iter().map(|s|s.id).collect::<Vec<_>>()})
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn validates_cache_counts_and_freezes_estimates() {
        let mut service = Service::default();
        let mut json = json!({"usage":{"input_tokens":100,"output_tokens":10,
            "input_tokens_details":{"cached_tokens":20,"cache_write_tokens":30}}});
        assert!(Charge::new(&json, &service, None, "测试").usd.is_none());
        service.rates = Some(Rates {
            input: 2.,
            output: 10.,
            cached: Some(1.),
            write: Some(3.),
            ..Default::default()
        });
        let item = Charge::new(&json, &service, None, "测试");
        assert_eq!(item.usd, Some(0.00031));
        assert_eq!(item.row()["amount"], "$0.00031");
        json["usage"]["input_tokens"] = json!(40);
        assert!(Charge::new(&json, &service, None, "测试").tokens.is_none());
        assert_eq!(dollars(0.), "$0.00");
    }
}
