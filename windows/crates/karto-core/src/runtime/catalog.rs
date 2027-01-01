use super::*;
use serde_json::Value;

pub(super) fn validate(root: &Path, t: &Target) -> Result<()> {
    let read = |file: &str| -> Result<Value> {
        Ok(serde_json::from_slice(&limited(
            &root.join("design").join(file),
            16 * 1024 * 1024,
        )?)?)
    };
    let binding = read("runtime.json")?;
    if binding["engineId"] != t.engine_id
        || binding["stampKey"] != t.stamp_key
        || binding["catalogVersion"] != t.catalog_version
    {
        return Err(Invalid);
    }
    let index = read("profiles_index.json")?;
    let verified = read("verified_games.json")?;
    if index["schema"] != 1 || verified["schema"] != 1 || index["engineCommit"] != t.engine_id[..40]
    {
        return Err(Invalid);
    }
    let profiles = index["profiles"].as_object().ok_or(Invalid)?;
    let summary = &index["summary"];
    let sw1 = profiles
        .values()
        .filter(|v| v["console"] == "switch1")
        .count();
    if summary["totalProfiles"] != profiles.len()
        || summary["switch1Profiles"] != sw1
        || summary["switch2Profiles"] != profiles.len() - sw1
        || !index["labels"]
            .as_object()
            .is_some_and(|m| m.values().all(Value::is_string))
    {
        return Err(Invalid);
    }
    for platform in ["mac", "android", "ios", "windows"] {
        let evidence = verified["platforms"][platform].as_object().ok_or(Invalid)?;
        let mut count = 0;
        for (id, p) in profiles {
            if id.len() != 16
                || !id
                    .bytes()
                    .all(|c| c.is_ascii_hexdigit() && !c.is_ascii_lowercase())
                || p["titleId"] != *id
                || !matches!(p["console"].as_str(), Some("switch1" | "switch2"))
                || !p["name"].is_string()
                || !p["hasPatchesPy"].is_boolean()
                || !p["multiProgram"].is_boolean()
                || !p["fpsTarget"].is_i64()
                || !p["fpsMax"].is_i64()
            {
                return Err(Invalid);
            }
            let entry = &p["platforms"][platform];
            let playable = entry["tier"] == "verified_playable";
            if playable != evidence.contains_key(id) {
                return Err(Invalid);
            }
            if playable {
                let proof = &evidence[id];
                if entry["note"] != proof["note"]
                    || entry["device"] != proof["device"]
                    || entry["report"] != proof["report"]
                    || !entry["report"].as_str().is_some_and(|s| {
                        s.starts_with("docs/reviews/") && s.ends_with(".md") && !s.contains("..")
                    })
                    || entry["device"].as_str().is_none_or(str::is_empty)
                {
                    return Err(Invalid);
                }
                count += 1;
            }
        }
        if evidence.len() != count || summary["verifiedCounts"][platform] != count {
            return Err(Invalid);
        }
    }
    crate::compat::CompatibilityCatalog::parse(&index.to_string())?;
    Ok(())
}
