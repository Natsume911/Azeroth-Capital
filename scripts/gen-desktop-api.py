#!/usr/bin/env python3
"""Generates the desktop app's bridge to the engine from the engine's own
UniFFI surface (crates/capital-ffi), so the Windows app and the Mac app get
exactly the same calls and the same records:

  desktop/src/generated/engine.ts       TypeScript types of every record and
                                        one typed function per engine call
  crates/capital-desktop/src/generated.rs  the Rust side: a call by name, with
                                        its arguments from JSON

Calls that take files, credentials or addresses are not exposed to the
window: the app layer (crates/capital-desktop/src/app.rs) makes them with
values it holds itself (the game folder it checked, the credentials in the
system's store).

    python3 scripts/gen-desktop-api.py          write both files
    python3 scripts/gen-desktop-api.py --check  fail if they are out of date
"""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LIB = ROOT / "crates/capital-ffi/src/lib.rs"
DTO = ROOT / "crates/capital-ffi/src/dto.rs"
TS_OUT = ROOT / "desktop/src/generated/engine.ts"
RS_OUT = ROOT / "crates/capital-desktop/src/generated.rs"

# Made by the app layer, with paths, credentials or addresses of its own.
HIDDEN = {
    "open",
    "refresh_market",
    "sync_profiles",
    "refresh_journal",
    "begin_battlenet_link",
    "complete_battlenet_link",
    "cancel_battlenet_link",
    "import_saved_variables_file",
    "import_from_game_folder",
    "export_addon_data",
    "game_map",
    "push_alerts",
    "test_notification_channel",
    "seed_demo",
    "maintenance",
    "clear_session",
    "save_settings",
    # It changes the settings, whose copy the app layer holds.
    "follow_played_market",
    "check_update",
    "download_update",
    # Going back to the previous version: the app layer's, with its own
    # version and installer name (it quits after).
    "launch_healthy",
    "rollback_plan",
    "keep_for_rollback",
    "prepare_rollback",
    "launch_check",
    "go_back_without_engine",
    "newer_data",
    "put_back_readable_copy",
    # The diagnostics take the secrets the app holds; a restore reloads
    # the app's state.
    "diagnostics_report",
    "restore_backup",
    # Free functions on paths.
    "detect_wow_install",
    "looks_like_wow_install",
    "find_saved_variables",
    "install_addon",
    "addon_state",
    # The process's own: the Mac app tells the engine its system's language.
    "set_system_language",
    # `app.set_clock`: the window knows the zone, the app layer passes it on.
    "set_clock",
    # The app layer says its failures in plain words itself, and every
    # error of a call comes to the window already said that way.
    "plain_error",
}

PRIMITIVE_TS = {
    "String": "string",
    "bool": "boolean",
    "i64": "number",
    "u64": "number",
    "i32": "number",
    "u32": "number",
    "u16": "number",
    "u8": "number",
    "i8": "number",
    "f64": "number",
    "f32": "number",
    "()": "null",
}


def split_args(text):
    """`a: T, b: Option<U<V, W>>` -> [("a", "T"), ("b", "Option<…>")]."""
    out, depth, cur = [], 0, ""
    for ch in text:
        if ch == "<":
            depth += 1
        elif ch == ">":
            depth -= 1
        if ch == "," and depth == 0:
            out.append(cur)
            cur = ""
        else:
            cur += ch
    if cur.strip():
        out.append(cur)
    pairs = []
    for a in out:
        a = a.strip()
        if not a or a in ("&self", "self"):
            continue
        name, ty = a.split(":", 1)
        pairs.append((name.strip(), ty.strip()))
    return pairs


def ts_type(ty):
    ty = ty.strip()
    m = re.fullmatch(r"Option<(.+)>", ty)
    if m:
        return f"{ts_type(m.group(1))} | null"
    m = re.fullmatch(r"Vec<(.+)>", ty)
    if m:
        inner = ts_type(m.group(1))
        return f"({inner})[]" if "|" in inner else f"{inner}[]"
    m = re.fullmatch(r"HashMap<String,\s*(.+)>", ty)
    if m:
        return f"Record<string, {ts_type(m.group(1))}>"
    m = re.fullmatch(r"\((.+)\)", ty)
    if m and "," in m.group(1):
        return "[" + ", ".join(ts_type(t) for t in m.group(1).split(",")) + "]"
    return PRIMITIVE_TS.get(ty, ty)


def camel(name):
    head, *rest = name.split("_")
    return head + "".join(p[:1].upper() + p[1:] for p in rest)


def parse_records():
    text = DTO.read_text(encoding="utf-8")
    records = []
    lines = text.splitlines()
    i = 0
    doc = []
    while i < len(lines):
        line = lines[i]
        s = line.strip()
        if s.startswith("///"):
            doc.append(s[3:].strip())
        elif s.startswith("#["):
            pass
        elif s.startswith("pub struct ") and s.endswith("{"):
            name = s[len("pub struct "):-1].strip()
            fields = []
            fdoc = []
            i += 1
            while i < len(lines) and lines[i].strip() != "}":
                f = lines[i].strip()
                if f.startswith("///"):
                    fdoc.append(f[3:].strip())
                elif f.startswith("pub "):
                    fname, fty = f[4:].rstrip(",").split(":", 1)
                    fields.append((fname.strip(), fty.strip(), fdoc))
                    fdoc = []
                elif f.startswith("#[") or not f:
                    pass
                else:
                    fdoc = []
                i += 1
            records.append((name, fields, doc))
            doc = []
        else:
            doc = []
        i += 1
    return records


def parse_calls():
    text = LIB.read_text(encoding="utf-8")
    calls = []
    in_engine = False
    pending_export = False
    for line in text.splitlines():
        s = line.strip()
        if s == "#[uniffi::export]":
            pending_export = True
            continue
        if line.startswith("impl AzerothEngine"):
            in_engine = pending_export
            pending_export = False
            continue
        if line.startswith("}"):
            in_engine = False
            continue
        m = re.match(r"(\s*)pub fn (\w+)\((.*)\)(?:\s*->\s*(.+?))?\s*\{$", line)
        if not m:
            if s and not s.startswith("//") and not s.startswith("#["):
                pending_export = pending_export and s.startswith("#")
            continue
        indent, name, args, ret = m.groups()
        method = in_engine and indent == "    "
        free = not indent and pending_export
        pending_export = False
        if not (method or free):
            continue
        ret = (ret or "()").strip()
        result = False
        rm = re.fullmatch(r"Result<(.+)>", ret)
        if rm:
            ret, result = rm.group(1), True
        calls.append({"name": name, "args": split_args(args), "ret": ret, "result": result, "method": method})
    return calls


def gen_ts(records, calls):
    out = [
        "// @generated by scripts/gen-desktop-api.py from crates/capital-ffi: do not edit.",
        "// The engine's records and calls, as the Mac app sees them through UniFFI.",
        "",
        'import { call } from "../bridge";',
        "",
    ]
    for name, fields, doc in records:
        if doc:
            out.append("/** " + " ".join(doc) + " */")
        out.append(f"export interface {name} {{")
        for fname, fty, fdoc in fields:
            if fdoc:
                out.append("  /** " + " ".join(fdoc) + " */")
            out.append(f"  {fname}: {ts_type(fty)};")
        out.append("}")
        out.append("")
    out.append("/** Every engine call the window may make. */")
    out.append("export const engine = {")
    for c in calls:
        if c["name"] in HIDDEN or c["ret"] == "Arc<Self>":
            continue
        params = ", ".join(f"{camel(a)}: {ts_type(t)}" for a, t in c["args"])
        body = "{ " + ", ".join(f"{a}: {camel(a)}" for a, _ in c["args"]) + " }" if c["args"] else "{}"
        out.append(f"  {camel(c['name'])}: ({params}) => call<{ts_type(c['ret'])}>(\"{c['name']}\", {body}),")
    out.append("};")
    out.append("")
    return "\n".join(out)


def gen_rs(calls):
    out = [
        "// @generated by scripts/gen-desktop-api.py from crates/capital-ffi/src/lib.rs: do not edit.",
        "//! The engine's calls by name, arguments from JSON: the ones the window may",
        "//! make. Calls on files, credentials and addresses are the app layer's.",
        "",
        "#![allow(clippy::redundant_closure_call, unused_imports)]",
        "",
        "use capital_ffi::*;",
        "use serde_json::Value;",
        "",
        "use crate::api::{arg, ok, ApiError};",
        "",
        "/// An engine method by name; `None` when the window may not call it.",
        "pub fn engine_call(engine: &AzerothEngine, method: &str, args: &Value) -> Option<Result<Value, ApiError>> {",
        "    let r = match method {",
    ]
    for c in calls:
        if not c["method"] or c["name"] in HIDDEN:
            continue
        lets = "".join(f"let {a}: {t} = arg(args, \"{a}\")?; " for a, t in c["args"])
        names = ", ".join(a for a, _ in c["args"])
        q = "?" if c["result"] else ""
        out.append(f"        \"{c['name']}\" => (|| -> Result<Value, ApiError> {{ {lets}ok(engine.{c['name']}({names}){q}) }})(),")
    out += [
        "        _ => return None,",
        "    };",
        "    Some(r)",
        "}",
        "",
        "/// A free function of the engine by name; `None` when the window may not call it.",
        "pub fn free_call(method: &str, args: &Value) -> Option<Result<Value, ApiError>> {",
        "    let r = match method {",
    ]
    for c in calls:
        if c["method"] or c["name"] in HIDDEN:
            continue
        lets = "".join(f"let {a}: {t} = arg(args, \"{a}\")?; " for a, t in c["args"])
        names = ", ".join(a for a, _ in c["args"])
        q = "?" if c["result"] else ""
        out.append(f"        \"{c['name']}\" => (|| -> Result<Value, ApiError> {{ {lets}ok({c['name']}({names}){q}) }})(),")
    out += [
        "        _ => return None,",
        "    };",
        "    Some(r)",
        "}",
        "",
    ]
    return "\n".join(out)


def main():
    records = parse_records()
    calls = parse_calls()
    files = {TS_OUT: gen_ts(records, calls), RS_OUT: gen_rs(calls)}
    if "--check" in sys.argv:
        stale = [str(p.relative_to(ROOT)) for p, text in files.items() if not p.exists() or p.read_text(encoding="utf-8") != text]
        if stale:
            print("out of date (run scripts/gen-desktop-api.py): " + ", ".join(stale))
            sys.exit(1)
        print(f"desktop bridge up to date: {len(records)} records, {len(calls)} calls")
        return
    for p, text in files.items():
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text, encoding="utf-8")
    print(f"wrote {len(records)} records and {len(calls)} calls")


if __name__ == "__main__":
    main()
