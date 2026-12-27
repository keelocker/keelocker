//! A window with unfinished work cannot just reopen the file. Keep its last
//! accepted source hash and require the original credentials even if that file
//! has since been replaced, deleted, or rekeyed.
use super::*;
use zeroize::Zeroize;

fn clear_draft(item: &mut CustomDataItem) {
    if let Some(CustomDataValue::Binary(key)) = &mut item.value {
        key.zeroize();
    }
}

#[derive(uniffi::Object)]
pub struct CorePausedVault {
    bytes: Vec<u8>,
    path: PathBuf,
    backup_root: Option<PathBuf>,
    hash: [u8; 32],
    dirty: bool,
    draft_id: Option<String>,
    unencodable: Option<Database>,
}

#[derive(uniffi::Record)]
pub struct CoreResumedVault {
    pub vault: Arc<CoreVault>,
    pub draft_key: Vec<u8>,
}

#[uniffi::export]
impl CoreVault {
    /// Consume the live session only after the in-memory KDBX round-trips.
    pub fn pause(&self, draft_key: Vec<u8>) -> Result<Arc<CorePausedVault>, CoreError> {
        let mut draft_key = Zeroizing::new(draft_key);
        if !matches!(draft_key.len(), 0 | 32) {
            return Err(CoreError::InvalidOperation);
        }
        let mut guard = self.guard()?;
        let s = guard.as_mut().ok_or(CoreError::InvalidOperation)?;
        let draft_id = (!draft_key.is_empty()).then(|| Uuid::new_v4().to_string());
        if let Some(id) = &draft_id {
            if s.db.meta.custom_data.contains_key(id) {
                return Err(CoreError::InvalidOperation);
            }
            s.db.meta.custom_data.insert(
                id.clone(),
                CustomDataItem {
                    value: Some(CustomDataValue::Binary(std::mem::take(&mut *draft_key))),
                    last_modification_time: None,
                },
            );
        }
        let prepared = s.next_save.take().and_then(|task| task.join().ok()?.ok());
        let encoded = io::encode(&s.db, &s.key, prepared);
        let mut draft = draft_id
            .as_ref()
            .and_then(|id| s.db.meta.custom_data.remove(id));
        let (bytes, preserve_model) = match encoded {
            Ok(bytes) => {
                if let Some(item) = draft.as_mut() {
                    clear_draft(item);
                }
                (bytes, false)
            }
            Err(_) => {
                // The unsaved edit itself may be why the writer rejected Save.
                // Never drop it or relax the limits. Gate that exceptional model
                // behind a small KDBX with the original KDF, dropping the key.
                let mut gate = Database::with_config(s.db.config.clone());
                if let (Some(id), Some(item)) = (&draft_id, draft) {
                    gate.meta.custom_data.insert(id.clone(), item);
                }
                let bytes = io::encode(&gate, &s.key, None);
                gate.meta.custom_data.values_mut().for_each(clear_draft);
                (bytes?, true)
            }
        };
        let s = guard.take().ok_or(CoreError::InvalidOperation)?;
        Ok(Arc::new(CorePausedVault {
            bytes,
            path: s.path,
            backup_root: s.backup_root,
            hash: s.hash,
            dirty: s.dirty,
            draft_id,
            unencodable: preserve_model.then_some(s.db),
        }))
    }
}

#[uniffi::export]
impl CorePausedVault {
    pub fn resume(
        &self,
        password: String,
        key_file: Option<String>,
    ) -> Result<CoreResumedVault, CoreError> {
        let password = Zeroizing::new(password);
        self.resume_key(recovery::credentials(&password, key_file)?)
    }

    pub fn resume_with_key_material(
        &self,
        material: Vec<u8>,
    ) -> Result<CoreResumedVault, CoreError> {
        self.resume_key(key_from_material(material)?)
    }
}

impl CorePausedVault {
    fn resume_key(&self, key: DatabaseKey) -> Result<CoreResumedVault, CoreError> {
        let mut db = io::load_bytes(&self.bytes, &key)?;
        let draft_key = if let Some(id) = &self.draft_id {
            match db.meta.custom_data.remove(id).and_then(|item| item.value) {
                Some(CustomDataValue::Binary(bytes)) if bytes.len() == 32 => bytes,
                _ => return Err(CoreError::CorruptedDatabase),
            }
        } else {
            Vec::new()
        };
        let vault = CoreVault::from_session(Session {
            db: self.unencodable.clone().unwrap_or(db),
            key,
            path: self.path.clone(),
            hash: self.hash,
            dirty: self.dirty,
            backup_root: self.backup_root.clone(),
            next_save: None,
        });
        Ok(CoreResumedVault { vault, draft_key })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fixture() -> Arc<CoreVault> {
        let file = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../KeeLockerTests/Fixtures/interop.kdbx");
        CoreVault::open(
            file.to_string_lossy().into_owned(),
            "fixture-password".into(),
            None,
        )
        .unwrap()
    }

    #[test]
    fn pause_drops_the_model_and_key_and_authenticates_the_snapshot() {
        let live = fixture();
        assert!(live.pause(vec![0; 31]).is_err());
        let mut paused = live.pause(vec![7; 32]).unwrap();
        assert!(live.guard().unwrap().is_none());
        assert!(paused.unencodable.is_none());
        let snapshot = Arc::get_mut(&mut paused).unwrap();
        *snapshot.bytes.last_mut().unwrap() ^= 1;
        assert!(snapshot.resume("fixture-password".into(), None).is_err());
    }

    #[test]
    fn rejected_model_still_requires_authentication_and_keeps_the_unsaved_edit() {
        let live = fixture();
        // A base64 string that would decode as binary fails model comparison.
        live.with(|s| {
            s.db.meta.custom_data.insert(
                "test".into(),
                CustomDataItem {
                    value: Some(CustomDataValue::String("YWJj".into())),
                    last_modification_time: None,
                },
            );
            s.dirty = true;
            Ok(())
        })
        .unwrap();
        let expected = live
            .with(|s| {
                let mut root = s.db.root_mut();
                let mut entry = root.add_entry();
                entry.set_protected("Password", "synthetic");
                entry.add_attachment("data", Value::protected(vec![0, 1, 255]));
                Ok(s.db.clone())
            })
            .unwrap();
        let paused = live.pause(vec![9; 32]).unwrap();
        assert!(live.guard().unwrap().is_none());
        assert!(paused.unencodable.is_some());
        assert!(paused.resume("wrong".into(), None).is_err());
        let resumed = paused.resume("fixture-password".into(), None).unwrap();
        assert_eq!(resumed.draft_key, [9; 32]);
        resumed
            .vault
            .with(|s| {
                assert!(s.dirty);
                assert!(s.db == expected);
                assert_eq!(
                    s.db.meta.custom_data["test"].value,
                    Some(CustomDataValue::String("YWJj".into()))
                );
                Ok(())
            })
            .unwrap();
    }
}
