use crate::models::*;
use keepass::db::{CustomDataValue, EntryRef, Icon};
use keepass::Database;

pub fn groups(db: &Database) -> Vec<CoreGroup> {
    let mut result = Vec::new();
    let mut pending = vec![(db.root().id(), String::new())];
    while let Some((id, parent_path)) = pending.pop() {
        let group = db.group(id).expect("existing group");
        let path = if parent_path.is_empty() {
            group.name.clone()
        } else {
            format!("{parent_path} / {}", group.name)
        };
        result.push(CoreGroup {
            id: group.id().to_string(),
            parent_id: group.parent().map(|p| p.id().to_string()),
            name: group.name.clone(),
            path: path.clone(),
            created_at: group.times.creation.map(|t| t.and_utc().timestamp()),
            modified_at: group
                .times
                .last_modification
                .map(|t| t.and_utc().timestamp()),
        });
        let ids: Vec<_> = group.group_ids().collect();
        for id in ids.into_iter().rev() {
            pending.push((id, path.clone()));
        }
    }
    result
}

pub const STANDARD: [&str; 5] = ["Title", "UserName", "Password", "URL", "Notes"];
pub const WEBSITE_ICON_ORIGIN: &str = "KeeLocker.WebsiteIcon.Origin";
pub const WEBSITE_ICON_UUID: &str = "KeeLocker.WebsiteIcon.UUID";
pub const MANUAL_ICON: &str = "KeeLocker.Icon.Manual";
pub const PROTECTED_WEBSITE_ICON_NAME: &str = "Website icon";

pub fn icon_identity(icon: &Icon) -> String {
    match icon {
        Icon::BuiltIn(id) => format!("builtin:{id}"),
        Icon::Custom(id) => format!("custom:{id}"),
    }
}

fn has_explicit_icon(source: &EntryRef<'_>) -> bool {
    let Some(CustomDataValue::String(identity)) = source
        .custom_data
        .get(MANUAL_ICON)
        .and_then(|v| v.value.as_ref())
    else {
        return false;
    };
    source
        .icon()
        .is_some_and(|icon| icon_identity(icon) == *identity)
}

fn website_icon_origin(source: &EntryRef<'_>) -> Option<String> {
    let Icon::Custom(id) = source.icon()? else {
        return None;
    };
    let Some(CustomDataValue::String(stored_id)) =
        &source.custom_data.get(WEBSITE_ICON_UUID)?.value
    else {
        return None;
    };
    // Another client may change the icon while retaining our CustomData.
    if uuid::Uuid::parse_str(stored_id).ok()? != id.uuid() {
        return None;
    }
    match &source.custom_data.get(WEBSITE_ICON_ORIGIN)?.value {
        Some(CustomDataValue::String(origin)) => Some(origin.clone()),
        _ => None,
    }
}

fn url_host(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    let after_scheme = if let Some((scheme, rest)) = trimmed.split_once("://") {
        if !matches!(scheme.to_ascii_lowercase().as_str(), "http" | "https") {
            return None;
        }
        rest
    } else {
        trimmed
    };
    let authority = after_scheme
        .split(['/', '?', '#'])
        .next()
        .filter(|s| !s.is_empty())?;
    let host_port = authority.rsplit('@').next().unwrap_or(authority);
    let host = if let Some(rest) = host_port.strip_prefix('[') {
        let end = rest.find(']')?;
        &rest[..end]
    } else {
        host_port.split(':').next().unwrap_or(host_port)
    };
    if host.is_empty() || host.contains(char::is_whitespace) {
        return None;
    }
    Some(host.to_ascii_lowercase())
}

type IconHostSet = std::collections::HashSet<(keepass::db::CustomIconId, String)>;

fn website_icon_hosts(db: &Database) -> (IconHostSet, IconHostSet) {
    let mut protected_hosts = std::collections::HashSet::new();
    let mut public_hosts = std::collections::HashSet::new();
    let mut record = |entry: &EntryRef<'_>| {
        let url_protected = entry.fields.get("URL").is_some_and(|v| v.is_protected());
        let target = if url_protected {
            &mut protected_hosts
        } else {
            &mut public_hosts
        };
        if let Some(Icon::Custom(icon_id)) = entry.icon() {
            if let Some(origin) = website_icon_origin(entry) {
                if let Some(host) = url_host(&origin) {
                    target.insert((*icon_id, host));
                }
            }
            if let Some(url) = entry.get_url() {
                if let Some(host) = url_host(url) {
                    target.insert((*icon_id, host));
                }
            }
        }
        if url_protected {
            if let (
                Some(CustomDataValue::String(stored_id)),
                Some(CustomDataValue::String(origin)),
            ) = (
                entry
                    .custom_data
                    .get(WEBSITE_ICON_UUID)
                    .and_then(|v| v.value.as_ref()),
                entry
                    .custom_data
                    .get(WEBSITE_ICON_ORIGIN)
                    .and_then(|v| v.value.as_ref()),
            ) {
                if let (Ok(uuid), Some(host)) = (uuid::Uuid::parse_str(stored_id), url_host(origin))
                {
                    if let Some(icon) = db
                        .iter_all_custom_icons()
                        .find(|icon| icon.id().uuid() == uuid)
                    {
                        protected_hosts.insert((icon.id(), host));
                    }
                }
            }
        }
    };
    for entry in db.iter_all_entries() {
        record(&entry);
        let count = entry.history.as_ref().map_or(0, |h| h.get_entries().len());
        for index in 0..count {
            if let Some(historical) = entry.historical(index) {
                record(&historical);
            }
        }
    }
    (protected_hosts, public_hosts)
}

fn sanitized_custom_icon(
    icon: keepass::db::CustomIconRef<'_>,
    protected_hosts: &IconHostSet,
    public_hosts: &IconHostSet,
) -> CoreCustomIcon {
    let name = icon.name.as_ref().map(|raw| {
        let normalized = raw
            .trim()
            .trim_start_matches('[')
            .trim_end_matches(']')
            .to_ascii_lowercase();
        let key = (icon.id(), normalized);
        if protected_hosts.contains(&key) && !public_hosts.contains(&key) {
            PROTECTED_WEBSITE_ICON_NAME.to_owned()
        } else {
            raw.clone()
        }
    });
    CoreCustomIcon {
        id: icon.id().to_string(),
        name,
        data: icon.data.clone(),
    }
}

pub fn custom_icons(db: &Database) -> Vec<CoreCustomIcon> {
    let (protected_hosts, public_hosts) = website_icon_hosts(db);
    let mut icons: Vec<_> = db
        .iter_all_custom_icons()
        .map(|icon| sanitized_custom_icon(icon, &protected_hosts, &public_hosts))
        .collect();
    icons.sort_by(|a, b| a.id.cmp(&b.id));
    icons
}

pub fn custom_icons_by_ids(
    db: &Database,
    icon_ids: &std::collections::HashSet<keepass::db::CustomIconId>,
) -> Vec<CoreCustomIcon> {
    if icon_ids.is_empty() {
        return Vec::new();
    }
    let (protected_hosts, public_hosts) = website_icon_hosts(db);
    let mut icons: Vec<_> = icon_ids
        .iter()
        .filter_map(|id| db.custom_icon(*id))
        .map(|icon| sanitized_custom_icon(icon, &protected_hosts, &public_hosts))
        .collect();
    icons.sort_by(|a, b| a.id.cmp(&b.id));
    icons
}

pub fn entry(source: EntryRef<'_>, secrets: bool) -> CoreEntry {
    let group_id = source.parent().id().to_string();
    entry_in_group(source, secrets, group_id)
}

pub fn entry_in_group(source: EntryRef<'_>, secrets: bool, group_id: String) -> CoreEntry {
    let mut custom_fields: Vec<_> = source
        .fields
        .iter()
        .filter(|(k, _)| !STANDARD.contains(&k.as_str()))
        .map(|(k, v)| CoreCustomField {
            name: k.clone(),
            value: if secrets || !v.is_protected() && k != "otp" {
                v.get().clone()
            } else {
                String::new()
            },
            protected: v.is_protected() || k == "otp",
        })
        .collect();
    custom_fields.sort_by(|a, b| a.name.cmp(&b.name));
    let otp = if secrets {
        source
            .get_otp()
            .ok()
            .filter(|o| o.period > 0 && (1..=10).contains(&o.digits))
            .and_then(|o| o.value_now().ok())
            .map(|o| CoreOtp {
                code: o.code,
                period: o.period.as_secs(),
            })
    } else {
        None
    };
    let protected_standard_fields: Vec<String> = STANDARD
        .iter()
        .filter(|&&key| source.fields.get(key).is_some_and(|v| v.is_protected()))
        .map(|&key| key.to_owned())
        .collect();
    let standard = |key: &str| {
        source
            .fields
            .get(key)
            .filter(|v| secrets || !v.is_protected())
            .map(|v| v.get().clone())
            .unwrap_or_default()
    };
    let website_protected = source.fields.get("URL").is_some_and(|v| v.is_protected());
    CoreEntry {
        id: source.id().to_string(),
        group_id,
        protected_standard_fields,
        title: standard("Title"),
        username: standard("UserName"),
        password: if secrets {
            source.get_password().unwrap_or_default().into()
        } else {
            String::new()
        },
        url: standard("URL"),
        notes: standard("Notes"),
        tags: source.tags.clone(),
        custom_fields,
        attachments: source
            .attachments_named()
            .map(|(n, a)| CoreAttachmentMetadata {
                name: n.into(),
                size: a.data.get().len() as u64,
            })
            .collect(),
        history_count: source
            .history
            .as_ref()
            .map_or(0, |h| h.get_entries().len() as u64),
        created_at: source.times.creation.map(|t| t.and_utc().timestamp()),
        modified_at: source
            .times
            .last_modification
            .map(|t| t.and_utc().timestamp()),
        otp,
        icon: source.icon().map(|icon| match icon {
            Icon::BuiltIn(id) => CoreIcon::BuiltIn { id: *id as u64 },
            Icon::Custom(id) => CoreIcon::Custom { id: id.to_string() },
        }),
        website_icon_origin: if secrets || !website_protected {
            website_icon_origin(&source)
        } else {
            None
        },
        has_explicit_icon: has_explicit_icon(&source),
    }
}
