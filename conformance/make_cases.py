"""Builds conformance cases: conformance/cases/<name>/{input.pst, case.json}.
Expected results come from the generator's model plus an independent reference of the
spec's matching rules. Written by Claude (Anthropic)."""
import json
import os
import random
import shutil
import struct
import sys
import datetime as dt

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pstgen as g  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "cases")
UTC = dt.timezone.utc


def T(y, mo=1, d=1, h=12, mi=0, s=0, us=0):
    return dt.datetime(y, mo, d, h, mi, s, us, tzinfo=UTC)


MAIL_PREFIXES = ("ipm.note", "ipm.schedule.meeting", "ipm.post", "report.")


def is_mail(cls):
    return (cls or "IPM.Note").lower().startswith(MAIL_PREFIXES)


def local_year(t):
    return str(t.astimezone().year) if t else "unknown"


def iso_local(t):
    return t.astimezone().isoformat(timespec="seconds") if t else None


# ------------------------------------------------------------------ expected inventory
def inventory(pst, damaged=()):
    folders = []

    def walk(f, path):
        for c in f.children:
            p = c.name if not path else path + "/" + c.name
            if c.search:
                continue
            entry = {"path": p, "items": 0, "mail_items": 0, "unreadable": 0, "by_year": {}, "classes": {}}
            for m in c.messages:
                if m in damaged:
                    entry["unreadable"] += 1
                    continue
                entry["items"] += 1
                cls = m.cls or "IPM.Note"
                entry["classes"][cls] = entry["classes"].get(cls, 0) + 1
                y = local_year(m.delivered or m.submitted)
                entry["by_year"][y] = entry["by_year"].get(y, 0) + 1
                if is_mail(m.cls):
                    entry["mail_items"] += 1
            folders.append(entry)
            walk(c, p)
    walk(pst.ipm, "")
    mail = [m for m in all_msgs(pst) if m not in damaged and is_mail(m.cls) and (m.delivered or m.submitted)]
    times = [m.delivered or m.submitted for m in mail]
    return {
        "items": sum(f["items"] for f in folders),
        "mail_items": sum(f["mail_items"] for f in folders),
        "unreadable_items": sum(f["unreadable"] for f in folders),
        "oldest_mail": iso_local(min(times)) if times else None,
        "newest_mail": iso_local(max(times)) if times else None,
        "folders": folders,
    }


def all_msgs(pst, f=None):
    f = f or pst.ipm
    out = []
    for c in f.children:
        if not c.search:
            out += c.messages
            out += all_msgs(pst, c)
    return out


def msg_folder_paths(pst):
    res = {}

    def walk(f, path):
        for c in f.children:
            p = c.name if not path else path + "/" + c.name
            for m in c.messages:
                res[id(m)] = p
            walk(c, p)
    walk(pst.ipm, "")
    return res


# ------------------------------------------------------------------ reference matching (spec "Matching")
def norm_id(x):
    if not x:
        return None
    x = x.strip()
    if x.startswith("<") and x.endswith(">"):
        x = x[1:-1].strip()
    return x.lower() or None


def fkey(subject, t):
    if t is None:
        return None
    t = t.astimezone(UTC).replace(microsecond=0)
    return ((subject or "").strip().lower(), t)


def parse_graph_time(s):
    return dt.datetime.fromisoformat(s.replace("Z", "+00:00")) if s else None


def reference_compare(pst, damaged, graph_folders):
    pst_items = []
    for m in all_msgs(pst):
        if m in damaged:
            continue
        pst_items.append({"id": norm_id(m.msg_id), "key": fkey(m.subject, m.delivered or m.submitted), "used": False,
                          "t": m.delivered or m.submitted, "mail": is_mail(m.cls)})
    box = []

    def walk(fs, path):
        for f in fs:
            p = f["displayName"] if not path else path + "/" + f["displayName"]
            for msg in f.get("messages", []):
                t = parse_graph_time(msg.get("receivedDateTime")) or parse_graph_time(msg.get("sentDateTime"))
                box.append({"folder": p, "id": norm_id(msg.get("internetMessageId")),
                            "key": fkey(msg.get("subject"), t), "t": t, "msg": msg, "match": None})
            walk(f.get("children", []), p)
    walk(graph_folders, "")
    # step 1: by id
    by_id = {}
    for it in pst_items:
        if it["id"]:
            by_id.setdefault(it["id"], []).append(it)
    for b in box:
        if b["id"] and by_id.get(b["id"]):
            for it in by_id[b["id"]]:
                if not it["used"]:
                    it["used"] = True
                    b["match"] = it
                    break
    # step 2: fallback
    order = sorted([b for b in box if not b["match"]],
                   key=lambda b: (b["t"] or dt.datetime.min.replace(tzinfo=UTC), b["folder"], (b["msg"].get("subject") or "")))
    for b in order:
        if not b["key"]:
            continue
        cands = [it for it in pst_items if not it["used"] and it["key"] == b["key"]]
        if b["id"]:
            cands = [it for it in cands if not it["id"]]
        else:
            cands.sort(key=lambda it: it["id"] is not None)
        if cands:
            cands[0]["used"] = True
            b["match"] = cands[0]
    limit = dt.datetime.now(UTC) + dt.timedelta(days=1)          # file last-write time + 1 day
    pst_times = [it["t"] for it in pst_items if it["t"] and it["mail"]]
    est = [t for t in pst_times if t <= limit]
    newest = max(est) if est else None
    oldest = min(pst_times) if pst_times else None
    res = {"messages": len(box), "in_pst": 0, "missing": 0, "after_export": 0, "folders": {}, "missing_list": []}
    for b in box:
        fe = res["folders"].setdefault(b["folder"], {"path": b["folder"], "messages": 0, "missing": 0, "by_year_missing": {}})
        fe["messages"] += 1
        if b["match"]:
            res["in_pst"] += 1
        elif newest and b["t"] and b["t"] > newest:
            res["after_export"] += 1
        else:
            res["missing"] += 1
            fe["missing"] += 1
            y = local_year(b["t"])
            fe["by_year_missing"][y] = fe["by_year_missing"].get(y, 0) + 1
            res["missing_list"].append(b)
    res["only_in_pst"] = sum(1 for it in pst_items if not it["used"] and it["mail"])
    res["cached_likely"] = bool(res["missing_list"]) and oldest is not None and all(
        b["t"] is not None and b["t"] < oldest for b in res["missing_list"])
    res["missing_list"].sort(key=lambda b: b["t"] or dt.datetime.min.replace(tzinfo=UTC), reverse=True)
    return res


def graph_folder_order(folders):
    out = []

    def walk(fs, path):
        for f in fs:
            p = f["displayName"] if not path else path + "/" + f["displayName"]
            out.append(p)
            walk(f.get("children", []), p)
    walk(folders, "")
    return out


# ------------------------------------------------------------------ builders
def gmsg(subject, t, mid=None, sender=("Ann", "ann@example.com"), sent=None, draft=False):
    return {"internetMessageId": mid, "receivedDateTime": t.strftime("%Y-%m-%dT%H:%M:%SZ") if t else None,
            "sentDateTime": (sent or t).strftime("%Y-%m-%dT%H:%M:%SZ") if (sent or t) else None,
            "subject": subject, "from": {"emailAddress": {"name": sender[0], "address": sender[1]}}, "isDraft": draft}


def write_case(name, pst=None, raw=None, args=None, expect=None, **extra):
    d = os.path.join(OUT, name)
    os.makedirs(d, exist_ok=True)
    if pst is not None:
        raw = pst.build()
    if raw is not None:
        with open(os.path.join(d, "input.pst"), "wb") as fh:
            fh.write(raw)
    case = {"args": args if args is not None else ["-Pst", "{dir}/input.pst", "-Json"], "expect": expect or {}}
    case.update(extra)
    with open(os.path.join(d, "case.json"), "w", encoding="utf-8") as fh:
        json.dump(case, fh, indent=1, ensure_ascii=False)


def base_pst(crypt=1, **kw):
    p = g.Pst("Mail backup", crypt=crypt, **kw)
    inbox = p.ipm.folder("Inbox")
    rec = inbox.folder("Receipts \U0001F9FE")
    sent = p.ipm.folder("Sent Items")
    cal = p.ipm.folder("Calendar", container_class="IPF.Appointment")
    p.ipm.folder("Saved search", search=True)
    p.ipm.folder("Empty folder")
    heb = p.ipm.folder("תיקייה")   # right-to-left name
    inbox.add(
        g.Message("Welcome", T(2019, 3, 2, 9), msg_id="<a1@example.com>", sender_name="Ann", sender_email="ann@example.com"),
        g.Message("Quarterly numbers", T(2021, 6, 30, 23, 30), msg_id="<a2@example.com>"),
        g.Message("Tabs\tand\x01controls", T(2024, 12, 31, 23, 59, 59), msg_id="<a3@example.com>"),
        g.Message("Meeting: plan", T(2024, 1, 5), msg_id="<a4@example.com>", cls="IPM.Schedule.Meeting.Request"),
        g.Message("Undeliverable", T(2024, 2, 1), cls="REPORT.IPM.Note.NDR"),
        g.Message("No date at all", None, msg_id="<a5@example.com>"),
        g.Message("Emoji \U0001F600 and مرحبا", T(2025, 7, 4), msg_id="<a6@example.com>"),
        g.Message("RE: hello", T(2023, 3, 3), prefix_len=4),                       # Outlook subject prefix marker
        g.Message("Café menu", T(2022, 2, 2), msg_id="<c1@example.com>", str8=True),  # PT_STRING8 props
        g.Message("Big size", T(2021, 1, 1), msg_id="<z1@example.com>", size_i8=True),    # 0x0E08 as PT_I8
        g.Message("Never dated", None, delivered_raw=0x7FFFFFFFFFFFFFFF, msg_id="<n1@example.com>"),
        g.Message("From the future", T(2090, 1, 1)),                                # junk far-future date
        g.Message("Sharing invite", T(2024, 4, 4), msg_id="<sh1@example.com>", cls="IPM.Sharing"),
    )
    rec.add(*[g.Message(f"Receipt {i}", T(2022 + i % 3, 1 + i % 12, 3), msg_id=f"<r{i}@shop.example>") for i in range(12)])
    sent.add(g.Message("Re: Welcome", None, submitted=T(2019, 3, 3, 8), msg_id="<s1@example.com>"),
             g.Message("Draft-ish", None, submitted=T(2020, 5, 5)))
    cal.add(g.Message("Dentist", T(2024, 3, 3), cls="IPM.Appointment"),
            g.Message("Contact", None, cls="IPM.Contact"))
    heb.add(g.Message("שלום", T(2023, 8, 8), msg_id="<h1@example.com>"))
    p.deleted.add(g.Message("Old spam", T(2020, 1, 1), msg_id="<d1@example.com>"))
    return p


def pst_expect(p, damaged=(), **more):
    inv = inventory(p, damaged)
    e = {"pst": inv}
    e.update(more)
    return e


def main():
    random.seed(7)
    shutil.rmtree(OUT, ignore_errors=True)
    os.makedirs(OUT)

    # ---- inventory, three encodings
    for crypt, name in ((1, "basic_permute"), (0, "crypt_none"), (2, "crypt_cyclic")):
        p = base_pst(crypt)
        write_case(name, p, expect=pst_expect(p, verdict="ok", findings=["PST_SUMMARY"],
                   encryption={0: "none", 1: "permute", 2: "cyclic"}[crypt], display_name="Mail backup"), exit=0)
    p = base_pst(1)
    write_case("text_report", p, args=["-Pst", "{dir}/input.pst"], exit=0,
               text_contains=["PST Coverage Check 0.1.0", "Inbox/Receipts \U0001F9FE", "[INFO]", "Mail from "],
               text_last_line="Verdict: ok", text_not_contains=["\x01", "Saved search"])

    # ---- deep structures
    # deep_subnode_nid_junk: same file with Outlook-style junk in the high 32 bits of subnode entry NIDs
    for case_name, junk in (("deep_structures", False), ("deep_subnode_nid_junk", True)):
        p = g.Pst("Deep", crypt=1, nbt_fanout=2, bbt_fanout=3, sl_fanout=2, bth_fanout=3,
                  heap_budget=400, matrix_in_subnode=True, x_fanout=2,
                  nid_high_junk=junk)
        big = p.ipm.folder("Big")
        for i in range(300):
            big.add(g.Message(f"Bulk {i}", T(2010 + i % 15, 1 + i % 12, 1 + i % 28, i % 24), msg_id=f"<bulk{i}@x>",
                              sender_name="S" * (i % 7)))
        big.add(g.Message("L" * 2500, T(2015, 5, 5), msg_id="<long@x>",
                          extra_props=[(0x1000, g.PT_STR, "body " * 2000)]))   # subject + body in subnodes
        nest = big
        for depth in range(12):
            nest = nest.folder(f"Level {depth}")
        nest.add(g.Message("Deep down", T(2018, 1, 1), msg_id="<deep@x>"))
        write_case(case_name, p, expect=pst_expect(p, verdict="ok"), exit=0, max_seconds=120)

    # ---- large
    p = g.Pst("Large", crypt=1)
    fl = [p.ipm.folder(f"Folder {k}") for k in range(20)]
    for i in range(20000):
        fl[i % 20].add(g.Message(f"Message {i}", T(2005 + i % 21, 1 + i % 12, 1 + i % 28), msg_id=f"<m{i}@big.example>"))
    write_case("large_20k", p, expect=pst_expect(p, verdict="ok"), exit=0, max_seconds=90)

    # ---- damage
    p = base_pst(1)
    victim = p.ipm.children[1].messages[1]          # Inbox / "Quarterly numbers"

    def flip(buf, pst, m=victim):
        bid = pst.node_bids[m.nid]
        ib, cb = pst.bbt[bid]
        buf[ib + cb // 2] ^= 0xFF
    p.hooks.append(flip)
    write_case("damaged_message", p, expect=pst_expect(p, damaged=[victim], verdict="action",
               findings=["PST_DAMAGED", "PST_SUMMARY"], finding_text={"PST_DAMAGED": ["1", "scanpst"]}), exit=2)

    # a folder's contents table is a structure, not an item: name it, never "N unreadable items"
    p = base_pst(1)
    receipts = p.ipm.children[1].children[0]        # Inbox / Receipts (12 messages)

    def flip_contents(buf, pst, f=receipts):
        bid = pst.node_bids[g.nid(f.nid >> 5, g.NT_CONTENTS)]
        ib, cb = pst.bbt[bid]
        buf[ib + cb // 2] ^= 0xFF
    p.hooks.append(flip_contents)
    write_case("damaged_contents_table", p, expect={"verdict": "action", "findings_include": ["PST_DAMAGED"],
               "finding_text": {"PST_DAMAGED": ["Receipts", "could not be read", "scanpst"]},
               "finding_text_absent": {"PST_DAMAGED": ["unreadable"]}}, exit=2)

    # a malformed display-only property (odd-length UTF-16) is treated as absent, never as damage
    p = base_pst(1)
    p.ipm.children[1].add(g.Message("Odd sender", T(2024, 5, 5), msg_id="<odd@x>",
                                    extra_props=[(0x0C1A, g.PT_STR, b"abc")]))
    write_case("malformed_sender", p, expect=pst_expect(p, verdict="ok"), exit=0)

    p = base_pst(1)
    p.hooks.append(lambda buf, pst: buf.__setitem__(0x40, buf[0x40] ^ 0x55))
    write_case("header_crc_bad", p, expect={"verdict": "action", "findings_include": ["PST_DAMAGED"]}, exit=2)

    good = base_pst(1).build()
    write_case("not_a_pst", raw=b"This is a text file, not a PST.\r\n" * 40,
               expect={"verdict": "action", "findings": ["NOT_A_PST"], "pst_only_path": True,
                       "finding_text": {"NOT_A_PST": ["not an Outlook data file"]}}, exit=2)
    ansi = bytearray(good)
    struct.pack_into("<H", ansi, 10, 14)
    struct.pack_into("<I", ansi, 4, g.crc(bytes(ansi[8:8 + 471])))
    struct.pack_into("<I", ansi, 0x20C, g.crc(bytes(ansi[8:8 + 516])))
    write_case("ansi_pst", raw=bytes(ansi), expect={"verdict": "action", "findings": ["PST_UNSUPPORTED"],
                                                   "finding_text": {"PST_UNSUPPORTED": ["ANSI"]}}, exit=2)
    write_case("truncated", raw=good[:len(good) // 2], expect={"verdict": "action"}, exit=2, max_seconds=30)
    write_case("empty_file", raw=b"", expect={"verdict": "action", "findings": ["NOT_A_PST"]}, exit=2)

    # NBT cycle: make the NBT root an intermediate page whose entry points back to itself
    p = base_pst(1, nbt_fanout=2)
    raw = bytearray(p.build())
    nbt_bid, nbt_ib = struct.unpack_from("<QQ", raw, 0xB4 + 0x24)
    struct.pack_into("<QQ", raw, nbt_ib + 8, nbt_bid, nbt_ib)        # first child -> root itself
    page = bytes(raw[nbt_ib:nbt_ib + 496])
    struct.pack_into("<I", raw, nbt_ib + 500, g.crc(page))
    write_case("nbt_cycle", raw=bytes(raw), expect={"verdict": "action"}, exit=2, max_seconds=30)

    # folder cycle: a folder whose hierarchy table lists the IPM subtree again
    p = base_pst(1)
    loop = p.ipm.children[1].folder("Loop")
    loop.children.append(g.Folder("Back to top", link_nid=0x8022))   # hierarchy row pointing at the IPM subtree
    write_case("folder_cycle", p, expect={"verdict": "action", "findings_include": ["PST_DAMAGED"]},
               exit=2, max_seconds=30)

    p = g.Pst("Empty", crypt=1)
    p.ipm.folder("Inbox")
    write_case("no_mail", p, expect=pst_expect(p, verdict="check", findings=["NO_MAIL", "PST_SUMMARY"]), exit=1)

    p = base_pst(1)
    write_case("locked", p, expect={"verdict": "action", "findings": ["PST_LOCKED"],
                                    "finding_text": {"PST_LOCKED": ["Close Outlook"]}}, exit=2, lock=True)
    write_case("locked_like_outlook", p, expect={"verdict": "action", "findings": ["PST_LOCKED"],
                                                 "finding_text": {"PST_LOCKED": ["Close Outlook"]}}, exit=2, lock="outlook")

    p = g.Pst("Top", crypt=1)
    p.ipm.add(g.Message("At the top", T(2020, 2, 2), msg_id="<top@x>"))
    p.ipm.folder("Inbox")
    exp = pst_expect(p, verdict="ok")
    exp["pst"]["folders"].insert(0, {"path": "(top)", "items": 1, "mail_items": 1, "unreadable": 0,
                                     "by_year": {local_year(T(2020, 2, 2)): 1}, "classes": {"IPM.Note": 1}})
    exp["pst"]["items"] += 1
    exp["pst"]["mail_items"] += 1
    exp["pst"]["oldest_mail"] = exp["pst"]["newest_mail"] = iso_local(T(2020, 2, 2))
    write_case("top_folder_items", p, expect=exp, exit=0)

    # ---- usage errors
    usage = {
        "usage_no_pst": [],
        "usage_missing_file": ["-Pst", "{dir}/nope.pst"],
        "usage_tenant_without_mailbox": ["-Pst", "{dir}/input.pst", "-Tenant", "consumers"],
        "usage_csv_without_mailbox": ["-Pst", "{dir}/input.pst", "-MissingCsv", "{dir}/m.csv"],
        "usage_unknown_option": ["-Pst", "{dir}/input.pst", "-Frobnicate"],
        "usage_duplicate": ["-Pst", "{dir}/input.pst", "-Pst", "{dir}/input.pst"],
        "usage_pst_no_value": ["-Pst"],
    }
    small = base_pst(1).build()
    for name, a in usage.items():
        write_case(name, raw=small, args=a, exit=3, usage=True)
    write_case("usage_bad_graph_host", raw=small, args=["-Pst", "{dir}/input.pst", "-Mailbox", "-Json"], exit=3,
               usage=True, env={"PSTCC_GRAPH_BASE": "http://example.com:8080", "PSTCC_TEST_TOKEN": "test-token"})

    # ---- mailbox comparison
    p = base_pst(1)
    gf = [
        {"id": "f-inbox", "displayName": "Inbox", "messages": [
            gmsg("Welcome", T(2019, 3, 2, 9), "<A1@EXAMPLE.COM>"),           # id match, case differs
            gmsg("Quarterly numbers", T(2021, 6, 30, 23, 30), " <a2@example.com> "),
            gmsg("Tabs\tand\x01controls", T(2024, 12, 31, 23, 59, 59), "<a3@example.com>"),
            gmsg("Meeting: plan", T(2024, 1, 5), "<a4@example.com>"),
            gmsg("undeliverable ", T(2024, 2, 1), None),                     # fallback key match (PST has no id)
            gmsg("Emoji \U0001F600 and مرحبا", T(2025, 7, 4), "<a6@example.com>"),
            gmsg("Older mail 1", T(2017, 4, 1), "<old1@example.com>"),       # missing, older than PST
            gmsg("Older mail 2", T(2018, 9, 9), "<old2@example.com>"),
            gmsg("=HYPERLINK(\"x\")", T(2016, 1, 1), "<old3@example.com>", sender=("-Eve", "eve@example.com")),
            gmsg("Brand new", T(2026, 1, 1), "<new1@example.com>"),          # after export
            gmsg("RE: hello", T(2023, 3, 3), None),                          # matches the prefix-marker subject
            gmsg("Café menu", T(2022, 2, 2), "<c1@example.com>"),
            gmsg("Big size", T(2021, 1, 1), "<z1@example.com>"),
            gmsg("Sharing invite", T(2024, 4, 4), "<sh1@example.com>"),     # non-mail class in the PST, still matched
        ], "children": [
            {"id": "f-rec", "displayName": "Receipts \U0001F9FE", "messages":
                [gmsg(f"Receipt {i}", T(2022 + i % 3, 1 + i % 12, 3), f"<r{i}@shop.example>") for i in range(12)],
             "children": []},
        ]},
        {"id": "f-sent", "displayName": "Sent Items", "messages": [
            gmsg("Re: Welcome", None, "<s1@example.com>", sent=T(2019, 3, 3, 8)),
            gmsg("Draft-ish", None, None, sent=T(2020, 5, 5), draft=True),
        ], "children": []},
        {"id": "f-arch", "displayName": "Archive", "messages": [
            gmsg("שלום", T(2023, 8, 8), "<h1@example.com>"),  # moved folder, still matched
            gmsg("Dup", T(2015, 1, 1), "<dup@example.com>"),
            gmsg("Dup", T(2015, 1, 1), "<dup@example.com>"),
        ], "children": []},
        {"id": "f-del", "displayName": "Deleted Items", "messages": [], "children": []},
    ]
    ref = reference_compare(p, (), gf)
    write_case("mailbox_compare", p, args=["-Pst", "{dir}/input.pst", "-Mailbox", "-Json", "-MissingCsv", "{dir}/missing.csv"],
               exit=1, graph={"account": "tester@example.com", "folders": gf, "page_size": 3, "throttle_once": True,
                              "odd_links": True, "hide_child_count": ["f-inbox"]},
               expect={"verdict": "missing", "mailbox": mailbox_expect(ref, gf, "tester@example.com"),
                       "findings": ["MISSING_MAIL", "CACHED_EXPORT_LIKELY", "PST_SUMMARY", "AFTER_EXPORT", "ONLY_IN_PST"],
                       "finding_text": {"MISSING_MAIL": [str(ref["missing"])], "CACHED_EXPORT_LIKELY": ["cached"]}},
               csv_expect=csv_rows(ref), max_seconds=90)
    write_case("mailbox_text", p, args=["-Pst", "{dir}/input.pst", "-Mailbox"], exit=1,
               graph={"account": "tester@example.com", "folders": gf, "page_size": 50},
               text_contains=["Missing from the PST", "Older mail 2", "tester@example.com"], text_last_line="Verdict: missing")

    # complete mailbox
    gf2 = json.loads(json.dumps(gf))
    gf2[0]["messages"] = [m for m in gf2[0]["messages"] if m["subject"] not in
                          ("Older mail 1", "Older mail 2", "=HYPERLINK(\"x\")", "Brand new")]
    gf2[2]["messages"] = gf2[2]["messages"][:1]
    ref2 = reference_compare(p, (), gf2)
    assert ref2["missing"] == 0, ref2["missing_list"]
    write_case("mailbox_complete", p, args=["-Pst", "{dir}/input.pst", "-Mailbox", "-Json"], exit=0,
               graph={"account": "tester@example.com", "folders": gf2, "page_size": 100},
               expect={"verdict": "ok", "mailbox": mailbox_expect(ref2, gf2, "tester@example.com"),
                       "findings_include": ["COMPLETE"]})

    # missing but not cached-shaped (a gap in the middle)
    gf3 = json.loads(json.dumps(gf2))
    gf3[0]["messages"].append(gmsg("Lost in 2022", T(2022, 6, 6), "<gap@example.com>"))
    ref3 = reference_compare(p, (), gf3)
    write_case("mailbox_gap", p, args=["-Pst", "{dir}/input.pst", "-Mailbox", "-Json"], exit=1,
               graph={"account": "tester@example.com", "folders": gf3, "page_size": 100},
               expect={"verdict": "missing", "mailbox": mailbox_expect(ref3, gf3, "tester@example.com"),
                       "findings_include": ["MISSING_MAIL"], "findings_exclude": ["CACHED_EXPORT_LIKELY"]})

    write_case("mailbox_changed", p, args=["-Pst", "{dir}/input.pst", "-Mailbox", "-Json"], exit=1,
               graph={"account": "tester@example.com", "folders": gf2, "page_size": 100, "total_off_by": {"f-sent": 1}},
               expect={"verdict": "check", "findings_include": ["MAILBOX_CHANGED", "COMPLETE"], "has_mailbox": True,
                       "finding_text": {"MAILBOX_CHANGED": ["Sent Items"]}})

    for name, fail, msg in (("graph_401", {"status": 401}, "HTTP 401"),
                            ("graph_403", {"status": 403}, "HTTP 403"),
                            ("graph_500", {"status": 500}, "HTTP 500")):
        write_case(name, p, args=["-Pst", "{dir}/input.pst", "-Mailbox", "-Json"], exit=4, usage=False,
                   graph={"account": "tester@example.com", "folders": gf2, "fail": fail},
                   stderr_contains=msg, stdout_empty=True, max_seconds=60)

    write_case("mailbox_me_fails", p, args=["-Pst", "{dir}/input.pst", "-Mailbox", "-Json"], exit=0,
               graph={"account": "tester@example.com", "folders": gf2, "me_status": 403},
               expect={"verdict": "ok", "has_mailbox": True, "account_null": True, "findings_include": ["COMPLETE"]})
    write_case("graph_foreign_nextlink", p, args=["-Pst", "{dir}/input.pst", "-Mailbox", "-Json"], exit=4,
               graph={"account": "tester@example.com", "folders": gf2, "page_size": 2, "foreign_next": True},
               stderr_contains="unexpected link", stdout_empty=True)
    write_case("no_access", p, expect={"verdict": "action", "findings": ["PST_NO_ACCESS"],
                                       "finding_text": {"PST_NO_ACCESS": ["permission"]}}, exit=2, deny_read=True)
    for name, ver, crypt, word in (("ost_4k", 36, 1, "OST"), ("wip_protected", 23, 0x10, "Windows Information Protection"),
                                   ("unknown_crypt", 23, 0x05, "0x05")):
        raw = bytearray(good)
        struct.pack_into("<H", raw, 10, ver)
        raw[0x201] = crypt
        struct.pack_into("<I", raw, 4, g.crc(bytes(raw[8:8 + 471])))
        struct.pack_into("<I", raw, 0x20C, g.crc(bytes(raw[8:8 + 516])))
        write_case(name, raw=bytes(raw), expect={"verdict": "action", "findings": ["PST_UNSUPPORTED"],
                                                "finding_text": {"PST_UNSUPPORTED": [word]}}, exit=2)

    write_case("csv_exists", p, args=["-Pst", "{dir}/input.pst", "-Mailbox", "-MissingCsv", "{dir}/input.pst"],
               exit=3, usage=True, graph={"account": "tester@example.com", "folders": gf2})
    print(f"wrote {len(os.listdir(OUT))} cases to {OUT}")


def mailbox_expect(ref, gf, account):
    order = graph_folder_order(gf)
    folders = [ref["folders"].get(p, {"path": p, "messages": 0, "missing": 0, "by_year_missing": {}}) for p in order]
    sample = [{"folder": b["folder"], "date": iso_local(b["t"]), "subject": b["msg"].get("subject") or ""}
              for b in ref["missing_list"][:50]]
    return {"account": account, "messages": ref["messages"], "in_pst": ref["in_pst"], "missing": ref["missing"],
            "after_export": ref["after_export"], "only_in_pst": ref["only_in_pst"], "folders": folders,
            "missing_sample": sample}


def csv_rows(ref):
    out = []
    for b in ref["missing_list"]:
        e = b["msg"]["from"]["emailAddress"]
        frm = f"{e['name']} <{e['address']}>"
        subj = b["msg"].get("subject") or ""
        row = [b["folder"], iso_local(b["t"]), frm, subj]
        out.append(["'" + c if c[:1] in ("=", "+", "-", "@", "\t", "\r") else c for c in row])
    return out


if __name__ == "__main__":
    main()
