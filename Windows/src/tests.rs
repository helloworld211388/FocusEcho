use crate::{
    ai::{Answer, Request, Service, Task},
    app::App,
    apps,
    archive::Archive,
    model::*,
};
use serde_json::{Value, json};
use std::{
    fs,
    io::{BufRead, BufReader, Read, Write},
    net::TcpListener,
    thread,
    time::Duration,
};
use uuid::Uuid;

struct Scratch(Archive);
impl Scratch {
    fn new() -> Self {
        let dir = std::env::temp_dir().join(format!("FocusEcho-test-{}", Uuid::new_v4()));
        fs::create_dir(&dir).unwrap();
        Self(Archive(dir))
    }
    fn open(&self) -> App {
        App::load(self.0.clone(), None).unwrap()
    }
}
impl Drop for Scratch {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0.0);
    }
}

fn start() -> Value {
    json!({"action":"start","goals":["  写周报  ","   ","校对"],"minutes":"1","selectedRules":["列提纲","不存在"]})
}
fn run(app: &mut App, p: Value) {
    app.handle("test", &p).unwrap();
}
fn moment(i: u64, app: &str, ambient: bool) -> Moment {
    Moment {
        id: Uuid::new_v4(),
        second: i,
        app: app.into(),
        window: "周报".into(),
        excerpt: format!("第 {i} 行"),
        source: "测试".into(),
        display: String::new(),
        ambient,
    }
}

#[test]
fn timer_recovers_paused_and_only_completes_once() {
    let data = Scratch::new();
    let mut app = data.open();
    assert_eq!(app.snapshot()["settings"]["record"], false);
    for m in ["", "0", "481", "1.2"] {
        let mut p = start();
        p["minutes"] = json!(m);
        assert!(app.handle("", &p).is_err());
    }
    run(
        &mut app,
        json!({"action":"saveRule","rule":"列提纲","tags":["周报","Code","code"]}),
    );
    run(
        &mut app,
        json!({"action":"saveRule","rule":"校对","tags":["CODE"]}),
    );
    assert_eq!(
        app.snapshot()["settings"]["ruleTags"]["校对"],
        json!(["Code"])
    );
    run(&mut app, start());
    assert!(app.handle("", &start()).is_err());
    assert_eq!(app.snapshot()["active"]["goals"], json!(["写周报", "校对"]));
    assert_eq!(app.snapshot()["active"]["rules"], json!(["列提纲"]));
    let t = app.active.as_ref().unwrap().since.unwrap();
    app.checkpoint(t + Duration::from_millis(15250)).unwrap();
    let mut restored = data.open();
    assert_eq!(restored.snapshot()["remaining"], 45);
    assert_eq!(restored.snapshot()["active"]["paused"], true);
    restored.tick(t + Duration::from_secs(1000)).unwrap();
    assert!(restored.finished.is_none());
    restored.pause(t).unwrap();
    restored.tick(t + Duration::from_millis(44749)).unwrap();
    assert!(restored.finished.is_none());
    restored.tick(t + Duration::from_millis(44750)).unwrap();
    assert_eq!(restored.finished.take().as_deref(), Some("仅结束计时"));
    assert_eq!(restored.snapshot()["sessions"][0]["completed"], true);
    run(&mut restored, json!({"action":"finish"}));
    assert!(restored.finished.is_none());
    assert_eq!(data.open().snapshot()["todayCount"], 1);
    assert!(!data.0.0.join("active.json").exists());
    let id = restored.snapshot()["work"]["id"].clone();
    run(
        &mut restored,
        json!({"action":"verdict","id":id,"index":0,"value":"kept"}),
    );
    let mut saved = data.open();
    saved.navigate("勋章", None);
    assert_eq!(saved.snapshot()["awards"], json!([1, 1, 1, 1]));
    saved.navigate("成长报告", None);
    assert_eq!(saved.snapshot()["growth"]["rules"][0]["kept"], 1);
    run(&mut saved, json!({"action":"delete","id":id}));
    assert_eq!(saved.snapshot()["growth"]["entries"], json!([]));
}

#[test]
fn early_finish_never_locks_or_earns_awards() {
    let data = Scratch::new();
    let mut app = data.open();
    run(
        &mut app,
        json!({"action":"setting","key":"finish","value":"锁定屏幕"}),
    );
    run(&mut app, start());
    let t = app.active.as_ref().unwrap().since.unwrap();
    app.pause(t + Duration::from_secs(12)).unwrap();
    run(&mut app, json!({"action":"finish"}));
    assert!(app.finished.is_none());
    assert_eq!(app.snapshot()["sessions"][0]["spent"], 12);
    app.navigate("勋章", None);
    assert_eq!(app.snapshot()["awards"], json!([0, 0, 0, 0]));
}

#[test]
fn pagination_deduplication_and_ambient_windows() {
    let data = Scratch::new();
    let mut s = Session::new(&start(), &Settings::default()).unwrap();
    for i in 0..245 {
        let m = moment(i, "Editor", false);
        s.timeline.append(m.clone());
        s.timeline.append(m);
        data.0.flush(&mut s).unwrap()
    }
    s.timeline.append(moment(246, "Mail", true));
    s.timeline.append(moment(247, "Editor", false));
    assert_eq!(s.timeline.switches, Some(0));
    s.timeline.append(moment(248, "Browser", false));
    assert_eq!(s.timeline.switches, Some(1));
    assert_eq!(data.0.moments(&s, Some(120)).unwrap()[0].second, 120);
    assert_eq!(data.0.moments(&s, None).unwrap().len(), 248);
    assert_eq!(s.timeline.archived_count, 240);
    data.0.delete(&s).unwrap();
    assert_eq!(fs::read_dir(&data.0.0).unwrap().count(), 0);
}

#[test]
fn exclusions_match_on_path_boundaries() {
    let settings = Settings {
        excluded_folders: vec![r"C:\Apps\Secret".into()],
        ..Default::default()
    };
    assert!(apps::excluded(r"C:\Windows\WECHAT.exe", &settings));
    assert!(apps::excluded(r"c:\apps\secret\foo.exe", &settings));
    assert!(!apps::excluded(r"C:\Apps\Secret2\foo.exe", &settings));
}

#[test]
fn credentials_stay_on_the_confirmed_endpoint() {
    let data = Scratch::new();
    let mut app = data.open();
    let mut s = Service {
        name: "Test".into(),
        model: "local".into(),
        ..Service::default()
    };
    for bad in [
        "http://remote.test",
        "https://user@test",
        "https://host/v1?key=a",
        "https://host/responses",
        "https://host/a#b",
    ] {
        s.address = bad.into();
        assert!(s.endpoint().is_err())
    }
    s.address = "https://one.test/".into();
    let endpoint = s.endpoint().unwrap().to_string();
    assert_eq!(endpoint, "https://one.test/v1/chat/completions");
    let fake = "example-only-unit-test-secret";
    run(
        &mut app,
        json!({"action":"saveService","service":s,"key":fake}),
    );
    assert_eq!(data.0.key(s.id, &endpoint, "").unwrap(), fake);
    assert!(
        data.0
            .key(s.id, "https://two.test/v1/chat/completions", "")
            .is_err()
    );
    assert!(!app.snapshot().to_string().contains(fake));
    for file in fs::read_dir(&data.0.0).unwrap() {
        assert!(
            !fs::read_to_string(file.unwrap().path())
                .unwrap()
                .contains(fake)
        );
    }
    run(&mut app, json!({"action":"removeService","id":s.id}));
    assert!(data.0.key(s.id, &endpoint, "").is_err());
}

#[test]
fn corrupt_cost_history_is_preserved() {
    let data = Scratch::new();
    fs::write(data.0.0.join("ai-usage.json"), "{").unwrap();
    let mut app = data.open();
    let usage = app.handle("", &json!({"action":"usage"})).unwrap().unwrap();
    assert_eq!(usage["readable"], false);
    assert_eq!(
        fs::read_to_string(data.0.0.join("ai-usage.json")).unwrap(),
        "{"
    );
}

#[tokio::test]
async fn local_service_accepts_both_apis_and_rejects_redirects() {
    for style in ["Responses", "Chat Completions", "redirect"] {
        let responses = style == "Responses";
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let address = format!("http://{}", listener.local_addr().unwrap());
        let server = thread::spawn(move || {
            let (mut sock, _) = listener.accept().unwrap();
            sock.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
            let mut reader = BufReader::new(&sock);
            let mut header = String::new();
            reader.read_line(&mut header).unwrap();
            let endpoint = if responses {
                "/v1/responses"
            } else {
                "/v1/chat/completions"
            };
            assert!(header.starts_with(&format!("POST {endpoint} ")));
            let mut size = 0;
            loop {
                header.clear();
                reader.read_line(&mut header).unwrap();
                if header.trim().is_empty() {
                    break;
                }
                if let Some(value) = header.to_lowercase().strip_prefix("content-length:") {
                    size = value.trim().parse().unwrap()
                }
            }
            let mut body = vec![0; size];
            reader.read_exact(&mut body).unwrap();
            let input: Value = serde_json::from_slice(&body).unwrap();
            assert!(!input.to_string().contains("demo@example.org"));
            if responses {
                assert_eq!(input["store"], false);
                assert!(input["input"].is_string())
            } else {
                assert!(input["messages"].is_array())
            }
            if style == "redirect" {
                sock.write_all(b"HTTP/1.1 307 Temporary Redirect\r\nLocation: http://127.0.0.1:1/leak\r\nContent-Length: 0\r\n\r\n").unwrap();
                return;
            }
            let reflection=json!({"review":"完成了提纲","checks":[{"rule":1,"evidence":1,"reason":"出现提纲","result":"kept"},
                {"rule":2,"evidence":2,"reason":"旁屏","result":"missed"}]}).to_string();
            let mut reply = if responses {
                json!({"output":[{"content":[{"type":"output_text","text":reflection}]}]})
            } else {
                json!({"choices":[{"message":{"content":reflection}}]})
            };
            reply["usage"] = json!({"input_tokens":4,"output_tokens":3});
            let reply = reply.to_string();
            write!(sock,"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\r\n{reply}",reply.len()).unwrap();
        });
        let data = Scratch::new();
        let service = Service {
            address,
            api: if responses {
                "Responses"
            } else {
                "Chat Completions"
            }
            .into(),
            ..Service::default()
        };
        let mut work = Session::new(&start(), &Settings::default()).unwrap();
        work.goals.push("demo@example.org".into());
        work.rules = vec!["提纲".into(), "核查".into()];
        work.judgments = vec![Judgment::default(); 2];
        work.judgments[0].manual = Some(Verdict::Missed);
        work.timeline.append(moment(1, "Editor", false));
        work.timeline.append(moment(2, "Other", true));
        let req = Request {
            service,
            key: String::new(),
            task: Task::Work {
                work: Box::new(work.clone()),
                chat: false,
                history: vec![],
                images: vec![],
                archive: data.0.clone(),
            },
        };
        let charges = std::cell::Cell::new(0);
        let result = req.run(|_| charges.set(charges.get() + 1)).await;
        server.join().unwrap();
        if style == "redirect" {
            assert!(result.err().unwrap().contains("307"));
            continue;
        }
        let Answer::Review(r) = result.unwrap() else {
            panic!()
        };
        r.apply(&mut work);
        assert_eq!(work.review, "完成了提纲");
        assert_eq!(work.judgments[0].result, Verdict::Kept);
        assert_eq!(work.judgments[0].effective(), Verdict::Missed);
        assert_eq!(work.judgments[1].result, Verdict::Unknown);
        assert_eq!(charges.get(), 1);
    }
}
