# Karto Engine Pin & Optional Hotfix Queue

Per [Decision D-016](../docs/05-decision-log.md) (Phase E0a), Karto pins its own MIT engine repository [`wufulin/karto-engine`](https://github.com/wufulin/karto-engine) at the commit SHA recorded in [`.upstream-ref`](../.upstream-ref) and syncs it into `engine/` via `python3 tools/engine.py sync`.

## Status After Phase E0a

- All 18 historical Karto patches (`brand/`, `android/`, `apple/`, `windows_x64/`) have been natively committed to `wufulin/karto-engine` (`main`, tagged `v0.6.0-e0a-base`, preserving bit-for-bit identical `dm/` and `scripts/` trees).
- [Engine PR #3](https://github.com/wufulin/karto-engine/pull/3) integrated both E4 fixes for Android address reservation and Vulkan shader validation. [`series`](series) is empty. When advancing `.upstream-ref`, compare the new engine with the previous patched tree before retiring a hotfix. Run `python3 -B tools/engine.py sync` and regenerate both compatibility catalogs with `python3 -B tools/generate_profiles_index.py`.
- General-purpose fixes continue to be upstreamed to `enjoyerofslop/droidplay-core` and `seedds/nxnative` per D-016.

## Emergency Hotfix Rules (When Non-Empty)

If a temporary hotfix must be staged in `patches/<scope>/` (`brand`, `android`, `apple`, `windows_x64`) before landing in `wufulin/karto-engine`:

1. Every `.patch` file must include `Subject:`, `Upstream-Status:` (`Submitted` / `Pending` / `Inappropriate` / `Backport` / `Accepted`), and `Reason:` headers.
2. Added `+` lines in patches must never introduce forbidden legacy identifiers or upstream user data directories (enforced by `python3 tools/ci_check.py`).
3. A patch already included in the pin can leave Git HEAD unchanged. The queue check rejects these empty patches. Verify before committing with `python3 -B tools/engine.py check && python3 -B tools/ci_check.py`.
