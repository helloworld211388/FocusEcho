use crate::model::*;
use serde::{Serialize, de::DeserializeOwned};
use std::{
    fs,
    path::PathBuf,
    ptr::{null, null_mut},
};
use uuid::Uuid;
use windows_sys::Win32::{Foundation::LocalFree, Security::Cryptography::*};

#[derive(Clone)]
pub struct Archive(pub PathBuf);

impl Archive {
    pub fn read<T: DeserializeOwned>(&self, name: &str) -> Result<Option<T>> {
        match fs::read(self.0.join(name)) {
            Ok(data) => serde_json::from_slice(&data)
                .map(Some)
                .map_err(|_| format!("无法读取 {name}，已保留原文件。")),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
            Err(e) => Err(e.to_string()),
        }
    }
    pub fn save<T: Serialize + ?Sized>(&self, name: &str, value: &T) -> Result<()> {
        let temp = self.0.join(format!("{name}.tmp"));
        let data = serde_json::to_vec(value).map_err(|e| e.to_string())?;
        fs::write(&temp, data)
            .and_then(|_| fs::rename(&temp, self.0.join(name)))
            .map_err(|e| {
                let _ = fs::remove_file(temp);
                format!("未能保存 {name}。{e}")
            })
    }
    pub fn remove(&self, name: &str) -> Result<()> {
        match fs::remove_file(self.0.join(name)) {
            Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(e.to_string()),
            _ => Ok(()),
        }
    }
    pub fn history(&self, notice: &mut String) -> Result<Vec<Session>> {
        let mut sessions = vec![];
        for entry in fs::read_dir(&self.0).map_err(|e| e.to_string())? {
            let name = entry
                .map_err(|e| e.to_string())?
                .file_name()
                .to_string_lossy()
                .into_owned();
            if !name.starts_with("session-") || !name.ends_with(".json") {
                continue;
            }
            match self.read::<Session>(&name) {
                Ok(Some(s))
                    if s.end.is_some()
                        && s.judgments.len() == s.rules.len()
                        && format!("session-{}.json", s.id) == name =>
                {
                    sessions.push(s)
                }
                _ => *notice = format!("无法读取 {name}，已保留原文件。"),
            }
        }
        sessions.sort_by_key(|s| std::cmp::Reverse(s.start));
        Ok(sessions)
    }
    pub fn save_session(&self, s: &Session) -> Result<()> {
        self.save(&format!("session-{}.json", s.id), s)
    }

    // A checkpoint references only complete pages. Keep a tail for deduplication.
    pub fn flush(&self, s: &mut Session) -> Result<()> {
        let t = &mut s.timeline;
        while t.entries.len() > PAGE {
            self.save(
                &format!("moments-{}-{}.json", s.id, t.archived_count),
                &t.entries[..PAGE],
            )?;
            t.archived_count += PAGE;
            t.entries.drain(..PAGE);
        }
        Ok(())
    }
    pub fn moments(&self, s: &Session, offset: Option<usize>) -> Result<Vec<Moment>> {
        let t = &s.timeline;
        let mut entries = vec![];
        for i in (0..t.archived_count).step_by(PAGE) {
            if offset.is_some_and(|x| x != i) {
                continue;
            }
            let page: Vec<Moment> = self
                .read(&format!("moments-{}-{i}.json", s.id))?
                .unwrap_or_default();
            if page.len() != PAGE {
                return Err("部分工作片段无法读取，请检查本地数据目录。".into());
            }
            entries.extend(page);
        }
        if offset.is_none_or(|i| i == t.archived_count) {
            entries.extend_from_slice(&t.entries)
        }
        Ok(entries)
    }
    pub fn delete(&self, s: &Session) -> Result<()> {
        if self
            .read::<Session>("active.json")?
            .is_some_and(|draft| draft.id == s.id)
        {
            self.remove("active.json")?
        }
        for i in (0..s.timeline.archived_count).step_by(PAGE) {
            self.remove(&format!("moments-{}-{i}.json", s.id))?
        }
        self.remove(&format!("session-{}.json", s.id))
    }

    pub fn key(&self, id: Uuid, url: &str, replacement: &str) -> Result<String> {
        let key = replacement.trim();
        if key.contains(char::is_whitespace) {
            return Err("密钥不能包含空格或换行。".into());
        }
        if !key.is_empty() {
            return Ok(key.to_owned());
        }
        if let Some(bytes) = self.read::<Vec<u8>>(&format!("credential-{id}.json"))?
            && let Ok(value) = protect(&bytes, &format!("{id}/{url}"), false)
            && let Ok(key) = String::from_utf8(value)
        {
            return Ok(key);
        }
        if reqwest::Url::parse(url).is_ok_and(|u| crate::ai::local(&u)) {
            return Ok(String::new());
        }
        Err("请填写密钥。变更服务地址或 Windows 用户后需重新填写。".into())
    }
    pub fn store_key(&self, id: Uuid, url: &str, key: &str) -> Result<()> {
        let name = format!("credential-{id}.json");
        if key.is_empty() {
            return self.remove(&name);
        }
        self.save(
            &name,
            &protect(key.as_bytes(), &format!("{id}/{url}"), true)?,
        )
    }
}

// DPAPI scoped to this Windows user and the exact confirmed service URL.
fn protect(input: &[u8], context: &str, encrypt: bool) -> Result<Vec<u8>> {
    let blob = |b: &[u8]| CRYPT_INTEGER_BLOB {
        cbData: b.len() as u32,
        pbData: b.as_ptr().cast_mut(),
    };
    let mut out = CRYPT_INTEGER_BLOB::default();
    unsafe {
        let success = if encrypt {
            CryptProtectData(
                &blob(input),
                null(),
                &blob(context.as_bytes()),
                null(),
                null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut out,
            )
        } else {
            CryptUnprotectData(
                &blob(input),
                null_mut(),
                &blob(context.as_bytes()),
                null(),
                null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut out,
            )
        };
        if success == 0 || out.pbData.is_null() {
            return Err("Windows 无法处理此密钥。".into());
        }
        let result = std::slice::from_raw_parts(out.pbData, out.cbData as usize).to_vec();
        LocalFree(out.pbData.cast());
        Ok(result)
    }
}
