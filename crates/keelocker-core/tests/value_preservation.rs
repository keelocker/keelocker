use keelocker_core::{CoreEntry, CoreVault};
use keepass::{config::KdfConfig, db::TOTP, Database, DatabaseKey};
use std::{
    fs,
    io::Write,
    path::Path,
    process::{Command, Stdio},
};

const PASSWORD: &str = "synthetic-value-preservation";

fn key() -> DatabaseKey {
    DatabaseKey::new().with_password(PASSWORD)
}

fn fixture(path: &Path) -> String {
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    db.meta.database_name = Some("   ".into());
    db.meta.database_description = Some(" \u{2003} ".into());
    db.meta.default_username = Some(" \t ".into());
    db.root_mut().notes = Some("   ".into());
    db.root_mut().default_autotype_sequence = Some("   ".into());
    let id = db
        .root_mut()
        .add_entry()
        .edit(|e| {
            e.set_unprotected("Title", "Historical synthetic entry");
            e.set_unprotected("Password", "   ");
            e.set_unprotected("Notes", " \u{2003} ");
            e.set_unprotected("Spaces", "   ");
            e.set_protected("ProtectedSpaces", "   ");
            e.set_unprotected("Mixed", " x ");
            e.set_unprotected("Empty", "");
            e.override_url = Some("   ".into());
        })
        .id();
    db.entry_mut(id).unwrap().edit_tracking(|e| {
        e.set_unprotected("Title", "Current synthetic entry");
    });
    db.save(&mut fs::File::create(path).unwrap(), key())
        .unwrap();
    id.to_string()
}

#[test]
fn standard_field_protection_survives_both_read_projections() {
    use keepass::db::{CustomDataItem, CustomDataValue};

    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("protected.kdbx");
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let protected_id = db
        .root_mut()
        .add_entry()
        .edit(|entry| {
            for (name, value) in [
                ("Title", "synthetic-secret-title"),
                ("UserName", "synthetic-secret-user"),
                ("Password", "synthetic-secret-pass"),
                ("URL", "https://secret.example.test/path"),
                ("Notes", "synthetic-backup-code-42"),
            ] {
                entry.set_protected(name, value);
            }
            let icon_id = entry.set_icon_custom_new(vec![0x89, b'P', b'N', b'G']).id();
            let icon_uuid = icon_id.to_string();
            entry.custom_data.insert(
                "KeeLocker.WebsiteIcon.Origin".into(),
                CustomDataItem {
                    value: Some(CustomDataValue::String(
                        "https://secret.example.test/".into(),
                    )),
                    last_modification_time: None,
                },
            );
            entry.custom_data.insert(
                "KeeLocker.WebsiteIcon.UUID".into(),
                CustomDataItem {
                    value: Some(CustomDataValue::String(icon_uuid)),
                    last_modification_time: None,
                },
            );
        })
        .id()
        .to_string();
    let plain_id = db
        .root_mut()
        .add_entry()
        .edit(|entry| {
            entry.set_unprotected("Title", "plain-title");
            entry.set_unprotected("UserName", "plain-user");
            entry.set_unprotected("Password", "plain-pass");
            entry.set_unprotected("URL", "https://plain.example.test");
            entry.set_unprotected("Notes", "plain-notes");
        })
        .id()
        .to_string();
    db.save(&mut fs::File::create(&path).unwrap(), key())
        .unwrap();

    let vault = CoreVault::open(path.to_string_lossy().into(), PASSWORD.into(), None).unwrap();
    let entries = vault.snapshot().unwrap().entries;
    let row = entries.iter().find(|e| e.id == protected_id).unwrap();
    let plain_row = entries.iter().find(|e| e.id == plain_id).unwrap();
    let detail = vault.entry(protected_id.clone()).unwrap();

    assert_eq!(
        row.protected_standard_fields,
        ["Title", "UserName", "Password", "URL", "Notes"]
    );
    assert_eq!(
        row.protected_standard_fields,
        detail.protected_standard_fields
    );
    assert_eq!(row.title, "");
    assert_eq!(row.username, "");
    assert_eq!(row.password, "");
    assert_eq!(row.url, "");
    assert_eq!(row.notes, "");
    assert_eq!(row.website_icon_origin, None);

    assert_eq!(detail.title, "synthetic-secret-title");
    assert_eq!(detail.username, "synthetic-secret-user");
    assert_eq!(detail.password, "synthetic-secret-pass");
    assert_eq!(detail.url, "https://secret.example.test/path");
    assert_eq!(detail.notes, "synthetic-backup-code-42");
    assert_eq!(
        detail.website_icon_origin.as_deref(),
        Some("https://secret.example.test/")
    );

    assert!(plain_row.protected_standard_fields.is_empty());
    assert_eq!(plain_row.title, "plain-title");
    assert_eq!(plain_row.username, "plain-user");
    assert_eq!(plain_row.password, "");
    assert_eq!(plain_row.url, "https://plain.example.test");
    assert_eq!(plain_row.notes, "plain-notes");

    vault
        .update_entry(
            protected_id.clone(),
            keelocker_core::CoreEntryEdit {
                title: "updated-secret-title".into(),
                username: "updated-secret-user".into(),
                password: "updated-secret-pass".into(),
                url: "https://updated.example.test".into(),
                notes: "updated-backup-code-99".into(),
                tags: vec![],
                custom_fields: vec![],
                icon: None,
            },
        )
        .unwrap();
    vault.save().unwrap();
    let reopened = CoreVault::open(path.to_string_lossy().into(), PASSWORD.into(), None).unwrap();
    let reopened_row = reopened
        .snapshot()
        .unwrap()
        .entries
        .into_iter()
        .find(|e| e.id == protected_id)
        .unwrap();
    assert_eq!(
        reopened_row.protected_standard_fields,
        ["Title", "UserName", "Password", "URL", "Notes"]
    );
    assert_eq!(reopened_row.title, "");
    assert_eq!(reopened_row.username, "");
    assert_eq!(reopened_row.password, "");
    assert_eq!(reopened_row.url, "");
    assert_eq!(reopened_row.notes, "");
    let reopened_detail = reopened.entry(protected_id.clone()).unwrap();
    assert_eq!(reopened_detail.notes, "updated-backup-code-99");
    let history = reopened.history(protected_id).unwrap();
    assert_eq!(history.len(), 1);
    assert_eq!(
        history[0].protected_standard_fields,
        ["Title", "UserName", "Password", "URL", "Notes"]
    );
    assert_eq!(history[0].notes, "synthetic-backup-code-42");
}

#[test]
fn protected_website_icon_names_are_sanitized_without_renaming_arbitrary_icons() {
    use keepass::db::{CustomDataItem, CustomDataValue};

    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("protected-icons.kdbx");
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };

    let secret_png = vec![0x89, b'P', b'N', b'G', b'\r', b'\n', 0x1a, b'\n', 1];
    let logo_png = vec![0x89, b'P', b'N', b'G', b'\r', b'\n', 0x1a, b'\n', 2];
    let shared_png = vec![0x89, b'P', b'N', b'G', b'\r', b'\n', 0x1a, b'\n', 3];
    let downloaded_png = vec![0x89, b'P', b'N', b'G', b'\r', b'\n', 0x1a, b'\n', 4];

    let mut secret_icon_uuid = String::new();
    let secret_entry_id = db
        .root_mut()
        .add_entry()
        .edit(|entry| {
            entry.set_unprotected("Title", "Secret Site");
            entry.set_protected("URL", "https://secret.example.test/login");
            let mut icon = entry.set_icon_custom_new(secret_png.clone());
            icon.name = Some("secret.example.test".into());
            secret_icon_uuid = icon.id().to_string();
            entry.custom_data.insert(
                "KeeLocker.WebsiteIcon.Origin".into(),
                CustomDataItem {
                    value: Some(CustomDataValue::String(
                        "https://secret.example.test/".into(),
                    )),
                    last_modification_time: None,
                },
            );
            entry.custom_data.insert(
                "KeeLocker.WebsiteIcon.UUID".into(),
                CustomDataItem {
                    value: Some(CustomDataValue::String(secret_icon_uuid.clone())),
                    last_modification_time: None,
                },
            );
        })
        .id()
        .to_string();

    let mut logo_icon_uuid = String::new();
    let arbitrary_entry_id = db
        .root_mut()
        .add_entry()
        .edit(|entry| {
            entry.set_unprotected("Title", "Private With Custom Logo");
            entry.set_protected("URL", "https://private.example.test/app");
            let mut icon = entry.set_icon_custom_new(logo_png.clone());
            icon.name = Some("Company Logo".into());
            logo_icon_uuid = icon.id().to_string();
        })
        .id()
        .to_string();

    let mut shared_icon_id = None;
    db.root_mut().add_entry().edit(|entry| {
        entry.set_unprotected("Title", "Public Shared");
        entry.set_unprotected("URL", "https://shared.example.test");
        let mut icon = entry.set_icon_custom_new(shared_png.clone());
        icon.name = Some("shared.example.test".into());
        shared_icon_id = Some(icon.id());
    });
    let shared_icon_id = shared_icon_id.unwrap();
    let shared_icon_uuid = shared_icon_id.to_string();
    db.root_mut().add_entry().edit(|entry| {
        entry.set_unprotected("Title", "Protected Shared");
        entry.set_protected("URL", "https://shared.example.test/secret");
        entry.set_icon_custom(shared_icon_id).unwrap();
    });

    db.save(&mut fs::File::create(&path).unwrap(), key())
        .unwrap();

    let vault = CoreVault::open(path.to_string_lossy().into(), PASSWORD.into(), None).unwrap();
    let snapshot_icons = vault.snapshot().unwrap().custom_icons;
    assert_eq!(
        snapshot_icons
            .iter()
            .find(|icon| icon.id == secret_icon_uuid)
            .unwrap()
            .name
            .as_deref(),
        Some("Website icon")
    );
    assert_eq!(
        snapshot_icons
            .iter()
            .find(|icon| icon.id == logo_icon_uuid)
            .unwrap()
            .name
            .as_deref(),
        Some("Company Logo")
    );
    assert_eq!(
        snapshot_icons
            .iter()
            .find(|icon| icon.id == shared_icon_uuid)
            .unwrap()
            .name
            .as_deref(),
        Some("shared.example.test")
    );

    let inspection = vault.inspect_entry(secret_entry_id, true).unwrap();
    assert_eq!(
        inspection
            .custom_icons
            .iter()
            .find(|icon| icon.id == secret_icon_uuid)
            .unwrap()
            .name
            .as_deref(),
        Some("Website icon")
    );

    vault
        .update_entry(
            arbitrary_entry_id,
            keelocker_core::CoreEntryEdit {
                title: "Private With Custom Logo".into(),
                username: String::new(),
                password: String::new(),
                url: "https://private.example.test/app".into(),
                notes: String::new(),
                tags: vec![],
                custom_fields: vec![],
                icon: Some(keelocker_core::CoreIconEdit::Website {
                    data: downloaded_png.clone(),
                    name: "private.example.test".into(),
                    origin: "https://private.example.test/".into(),
                }),
            },
        )
        .unwrap();
    vault.save().unwrap();

    let raw_db = Database::parse(&fs::read(&path).unwrap(), key()).unwrap();
    let stored = raw_db
        .iter_all_custom_icons()
        .find(|icon| icon.data == downloaded_png)
        .unwrap();
    assert_eq!(stored.name.as_deref(), Some("Website icon"));
}

fn assert_entry(entry: CoreEntry) {
    assert_eq!(entry.password, "   ");
    assert_eq!(entry.notes, " \u{2003} ");
    for (name, value, protected) in [
        ("Spaces", "   ", false),
        ("ProtectedSpaces", "   ", true),
        ("Mixed", " x ", false),
        ("Empty", "", false),
    ] {
        let field = entry.custom_fields.iter().find(|f| f.name == name).unwrap();
        assert_eq!(field.value, value, "{name}");
        assert_eq!(field.protected, protected, "{name}");
    }
}

#[test]
fn whitespace_values_survive_open_history_and_unrelated_saves() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("synthetic.kdbx");
    let id = fixture(&path);
    let original_xml = Database::get_xml(&mut fs::File::open(&path).unwrap(), key()).unwrap();
    assert!(String::from_utf8(original_xml)
        .unwrap()
        .contains("<Value>   </Value>"));
    let vault = CoreVault::open(path.to_string_lossy().into(), PASSWORD.into(), None).unwrap();
    assert_entry(vault.entry(id.clone()).unwrap());
    let history = vault.history(id.clone()).unwrap();
    assert_eq!(history.len(), 1);
    assert_entry(history.into_iter().next().unwrap());
    for name in ["Unrelated rename 1", "Unrelated rename 2"] {
        vault
            .rename_group(vault.snapshot().unwrap().info.root_id, name.into())
            .unwrap();
        vault.save().unwrap();
    }
    let reopened = CoreVault::open(path.to_string_lossy().into(), PASSWORD.into(), None).unwrap();
    assert_entry(reopened.entry(id.clone()).unwrap());
    assert_entry(reopened.history(id).unwrap().into_iter().next().unwrap());
    let db = Database::parse(&fs::read(path).unwrap(), key()).unwrap();
    assert_eq!(db.meta.database_name.as_deref(), Some("   "));
    assert_eq!(db.meta.database_description.as_deref(), Some(" \u{2003} "));
    assert_eq!(db.meta.default_username.as_deref(), Some(" \t "));
    assert_eq!(db.root().notes.as_deref(), Some("   "));
    assert_eq!(db.root().default_autotype_sequence.as_deref(), Some("   "));
    assert_eq!(
        db.iter_all_entries()
            .next()
            .unwrap()
            .override_url
            .as_deref(),
        Some("   ")
    );
}

#[test]
fn blank_tag_lists_allow_unrelated_saves() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("blank-tags.kdbx");
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    db.root_mut().tags = vec!["   ".into()];
    db.root_mut().add_entry().tags = vec![" \u{2003} ".into()];
    db.save(&mut fs::File::create(&path).unwrap(), key())
        .unwrap();
    let vault = CoreVault::open(path.to_string_lossy().into(), PASSWORD.into(), None).unwrap();
    vault
        .rename_group(
            vault.snapshot().unwrap().info.root_id,
            "Unrelated rename".into(),
        )
        .unwrap();
    vault.save().unwrap();
    let db = Database::parse(&fs::read(&path).unwrap(), key()).unwrap();
    assert!(db.root().tags.is_empty());
    assert!(db.iter_all_entries().next().unwrap().tags.is_empty());
}

#[test]
fn otp_generation_accepts_only_time_based_uri_types() {
    let secret = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ";
    let totp: TOTP = format!("otpauth://totp/Synthetic?secret={secret}")
        .parse()
        .unwrap();
    assert_eq!(totp.period, 30);
    assert_eq!(totp.digits, 6);
    assert_eq!(totp.value_at(59).code, "287082");
    for kind in ["hotp", "unknown", ""] {
        let raw = format!("otpauth://{kind}/Synthetic?secret={secret}&counter=0");
        assert!(raw.parse::<TOTP>().is_err(), "unsupported OTP type {kind}");
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("unsupported-otp.kdbx");
        let mut db = Database::new();
        db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        let id = db
            .root_mut()
            .add_entry()
            .edit(|entry| {
                entry.set_unprotected("Title", "Synthetic unsupported OTP");
                entry.set_unprotected("otp", &raw);
            })
            .id()
            .to_string();
        db.save(&mut fs::File::create(&path).unwrap(), key())
            .unwrap();
        let vault = CoreVault::open(path.to_string_lossy().into(), PASSWORD.into(), None).unwrap();
        vault
            .rename_group(
                vault.snapshot().unwrap().info.root_id,
                "Unrelated edit".into(),
            )
            .unwrap();
        vault.save().unwrap();
        let reopened =
            CoreVault::open(path.to_string_lossy().into(), PASSWORD.into(), None).unwrap();
        let entry = reopened.entry(id).unwrap();
        assert!(entry.otp.is_none());
        assert_eq!(
            entry
                .custom_fields
                .iter()
                .find(|field| field.name == "otp")
                .unwrap()
                .value,
            raw
        );
    }
}

#[test]
#[ignore = "requires KeePassXC CLI"]
fn keepassxc_preserves_whitespace_after_keelocker_save() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("synthetic.kdbx");
    fixture(&path);
    let vault = CoreVault::open(path.to_string_lossy().into(), PASSWORD.into(), None).unwrap();
    vault
        .rename_group(
            vault.snapshot().unwrap().info.root_id,
            "Unrelated change".into(),
        )
        .unwrap();
    vault.save().unwrap();
    let cli = std::env::var("KEEPASSXC_CLI")
        .unwrap_or_else(|_| "/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli".into());
    let mut child = Command::new(cli)
        .args(["export", "--quiet"])
        .arg(&path)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .expect("KeePassXC CLI required for interoperability tests");
    writeln!(child.stdin.take().unwrap(), "{PASSWORD}").unwrap();
    let result = child.wait_with_output().unwrap();
    assert!(
        result.status.success(),
        "KeePassXC export failed; output intentionally withheld"
    );
    let text = std::str::from_utf8(&result.stdout).unwrap();
    let xml = roxmltree::Document::parse(text).unwrap();
    let mut checked = 0;
    for entry in xml.descendants().filter(|n| n.has_tag_name("Entry")) {
        for field in entry.children().filter(|n| n.has_tag_name("String")) {
            let name = field
                .children()
                .find(|n| n.has_tag_name("Key"))
                .unwrap()
                .text()
                .unwrap();
            let expected = match name {
                "Password" | "Spaces" | "ProtectedSpaces" => "   ",
                "Notes" => " \u{2003} ",
                "Mixed" => " x ",
                "Empty" => "",
                _ => continue,
            };
            let value = field
                .children()
                .find(|n| n.has_tag_name("Value"))
                .unwrap()
                .text()
                .unwrap_or("");
            assert_eq!(value, expected, "{name}");
            checked += 1;
        }
    }
    assert_eq!(checked, 12, "six fields in current and historical versions");
}
