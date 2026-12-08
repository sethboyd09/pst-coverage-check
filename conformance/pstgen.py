"""Minimal Unicode PST writer for the conformance suite ([MS-PST]).

Builds a self-consistent PST with a message store, the mandatory nodes, a folder tree and
messages. Knobs force the rarer structures (deep B-trees, SIBLOCKs, multi-block heaps,
XBLOCKs, row matrices in subnodes, values in subnodes) so a reader is exercised on them.
Written by Claude (Anthropic) from the public spec; independent of the reader under test.
"""
import struct
import datetime as _dt

# ---------------------------------------------------------------- encoding tables (MS-PST 5.1)
_CRYPT = bytes([
65,54,19,98,168,33,110,187,244,22,204,4,127,100,232,93,30,242,203,42,116,197,94,53,
210,149,71,158,150,45,154,136,76,125,132,63,219,172,49,182,72,95,246,196,216,57,139,231,
35,59,56,142,200,193,223,37,177,32,165,70,96,78,156,251,170,211,86,81,69,124,85,0,
7,201,43,157,133,155,9,160,143,173,179,15,99,171,137,75,215,167,21,90,113,102,66,191,
38,74,107,152,250,234,119,83,178,112,5,44,253,89,58,134,126,206,6,235,130,120,87,199,
141,67,175,180,28,212,91,205,226,233,39,79,195,8,114,128,207,176,239,245,40,109,190,48,
77,52,146,213,14,60,34,50,229,228,249,159,194,209,10,129,18,225,238,145,131,118,227,151,
230,97,138,23,121,164,183,220,144,122,92,140,2,166,202,105,222,80,26,17,147,185,82,135,
88,252,237,29,55,73,27,106,224,41,51,153,189,108,217,148,243,64,84,111,240,198,115,184,
214,62,101,24,68,31,221,103,16,241,12,25,236,174,3,161,20,123,169,11,255,248,163,192,
162,1,247,46,188,36,104,117,13,254,186,47,181,208,218,61,
20,83,15,86,179,200,122,156,235,101,72,23,22,21,159,2,204,84,124,131,0,13,12,11,
162,98,168,118,219,217,237,199,197,164,220,172,133,116,214,208,167,155,174,154,150,113,102,195,
99,153,184,221,115,146,142,132,125,165,94,209,93,147,177,87,81,80,128,137,82,148,79,78,
10,107,188,141,127,110,71,70,65,64,68,1,17,203,3,63,247,244,225,169,143,60,58,249,
251,240,25,48,130,9,46,201,157,160,134,73,238,111,77,109,196,45,129,52,37,135,27,136,
170,252,6,161,18,56,253,76,66,114,100,19,55,36,106,117,119,67,255,230,180,75,54,92,
228,216,53,61,69,185,44,236,183,49,43,41,7,104,163,14,105,123,24,158,33,57,190,40,
26,91,120,245,35,202,42,176,175,62,254,4,140,231,229,152,50,149,211,246,74,232,166,234,
233,243,213,47,112,32,242,31,5,103,173,85,16,206,205,227,39,59,218,186,215,194,38,212,
145,29,210,28,34,51,248,250,241,90,239,207,144,182,139,181,189,192,191,8,151,30,108,226,
97,224,198,193,89,171,187,88,222,95,223,96,121,126,178,138,
71,241,180,230,11,106,114,72,133,78,158,235,226,248,148,83,224,187,160,2,232,90,9,171,
219,227,186,198,124,195,16,221,57,5,150,48,245,55,96,130,140,201,19,74,107,29,243,251,
143,38,151,202,145,23,1,196,50,45,110,49,149,255,217,35,209,0,94,121,220,68,59,26,
40,197,97,87,32,144,61,131,185,67,190,103,210,70,66,118,192,109,91,126,178,15,22,41,
60,169,3,84,13,218,93,223,246,183,199,98,205,141,6,211,105,92,134,214,20,247,165,102,
117,172,177,233,69,33,112,12,135,159,116,164,34,76,111,191,31,86,170,46,179,120,51,80,
176,163,146,188,207,25,28,167,99,203,30,77,62,75,27,155,79,231,240,238,173,58,181,89,
4,234,64,85,37,81,229,122,137,56,104,82,123,252,39,174,215,189,250,7,244,204,142,95,
239,53,156,132,43,21,213,119,52,73,182,18,10,127,113,136,253,157,24,65,125,147,216,88,
44,206,254,36,175,222,184,54,200,161,128,166,153,152,168,47,14,129,101,115,228,194,162,138,
212,225,17,208,8,139,42,242,237,154,100,63,193,108,249,236])
R, S, I = _CRYPT[0:256], _CRYPT[256:512], _CRYPT[512:768]
assert len(_CRYPT) == 768
assert all(I[R[b]] == b for b in range(256)), "mpbbR/mpbbI are not inverse"
assert sorted(S) == list(range(256)), "mpbbS is not a permutation"


def permute_encode(data):
    return bytes(R[b] for b in data)


def permute_decode(data):
    return bytes(I[b] for b in data)


def cyclic(data, key):
    """CryptCyclic (MS-PST 5.2). The same function encodes and decodes."""
    w = (key ^ (key >> 16)) & 0xFFFF
    out = bytearray(len(data))
    for i, b in enumerate(data):
        b = (b + w) & 0xFF
        b = R[b]
        b = (b + (w >> 8)) & 0xFF
        b = S[b]
        b = (b - (w >> 8)) & 0xFF
        b = I[b]
        b = (b - w) & 0xFF
        out[i] = b
        w = (w + 1) & 0xFFFF
    return bytes(out)


# ---------------------------------------------------------------- CRC (MS-PST 5.3): seed 0, no inversion
_T = []
for _n in range(256):
    _c = _n
    for _ in range(8):
        _c = (_c >> 1) ^ 0xEDB88320 if _c & 1 else _c >> 1
    _T.append(_c)


def crc(data):
    c = 0
    for b in data:
        c = _T[(c ^ b) & 0xFF] ^ (c >> 8)
    return c


def sig(ib, bid):
    v = (ib ^ bid) & 0xFFFFFFFF
    return ((v >> 16) ^ v) & 0xFFFF


# ---------------------------------------------------------------- property types and helpers
PT_I16, PT_I32, PT_BOOL, PT_I64, PT_TIME, PT_STR, PT_BIN = 0x2, 0x3, 0xB, 0x14, 0x40, 0x1F, 0x102
PT_STR8 = 0x1E
FIXED = {PT_I16: 2, PT_I32: 4, PT_BOOL: 1, PT_I64: 8, PT_TIME: 8}

NT_HID, NT_INTERNAL, NT_FOLDER, NT_SEARCH_FOLDER, NT_MESSAGE = 0, 1, 2, 3, 4
NT_HIER, NT_CONTENTS, NT_ASSOC, NT_SEARCH_CONTENTS, NT_ATTACH_T, NT_RECIP_T, NT_LTP = 0xD, 0xE, 0xF, 0x10, 0x11, 0x12, 0x1F

EPOCH = _dt.datetime(1601, 1, 1, tzinfo=_dt.timezone.utc)


def filetime(dt):
    """aware datetime -> FILETIME int"""
    delta = dt - EPOCH
    return (delta.days * 86400 + delta.seconds) * 10_000_000 + delta.microseconds * 10


def nid(index, ntype):
    return (index << 5) | ntype


def encode_value(ptype, value):
    if ptype == PT_STR:
        return value.encode("utf-16-le") if isinstance(value, str) else bytes(value)
    if ptype == PT_STR8:
        return value.encode("cp1252") if isinstance(value, str) else bytes(value)
    if ptype == PT_BIN:
        return bytes(value)
    if ptype == PT_I16:
        return struct.pack("<h", value)
    if ptype == PT_I32:
        return struct.pack("<i", value) if value < 0x80000000 else struct.pack("<I", value)
    if ptype == PT_BOOL:
        return bytes([1 if value else 0])
    if ptype in (PT_I64,):
        return struct.pack("<q", value)
    if ptype == PT_TIME:
        return struct.pack("<Q", filetime(value) if isinstance(value, _dt.datetime) else value)
    raise ValueError(ptype)


MAX_ALLOC = 3580
BLOCK_DATA = 8176


# ---------------------------------------------------------------- Node: data chunks + subnodes
class Node:
    def __init__(self, nid_, parent=0):
        self.nid = nid_
        self.parent = parent
        self.chunks = [b""]        # list of block payloads (unencoded)
        self.subnodes = {}         # nid -> Node
        self.next_sub = 1

    def new_subnode_nid(self):
        n = nid(self.next_sub, NT_LTP)
        self.next_sub += 1
        return n

    def add_subnode_data(self, data):
        sn = Node(self.new_subnode_nid())
        sn.chunks = [data[i:i + BLOCK_DATA] for i in range(0, len(data), BLOCK_DATA)] or [b""]
        self.subnodes[sn.nid] = sn
        return sn.nid


# ---------------------------------------------------------------- Heap-on-Node
class Heap:
    """Collects allocations; lays them out over blocks when built."""

    def __init__(self, client_sig, block_budget=BLOCK_DATA):
        self.client_sig = client_sig
        self.items = []            # bytes per allocation (in order)
        self.user_root = 0
        self.block_budget = block_budget
        self._hids = None

    def alloc(self, data):
        assert len(data) <= MAX_ALLOC
        self.items.append(bytes(data))
        return ("ref", len(self.items) - 1)      # resolved to a HID in build()

    def build(self):
        """Returns (chunks, hid_of_item list)."""
        # pass 1: assign items to blocks
        layout = []                # per block: list of item idx
        cur, used = [], None

        def hdr_size(bi):
            if bi == 0:
                return 12
            if bi >= 8 and (bi - 8) % 128 == 0:
                return 66
            return 2

        bi = 0
        used = hdr_size(0)
        for idx, it in enumerate(self.items):
            need = len(it)
            # page map grows by 2 per alloc; keep room for it (+4 header +2 last entry +1 align)
            pm = 4 + 2 * (len(cur) + 2) + 1
            if used + need + pm > self.block_budget and cur:
                layout.append(cur)
                bi += 1
                cur, used = [], hdr_size(bi)
            cur.append(idx)
            used += need
        layout.append(cur)
        hid = [0] * len(self.items)
        for b, idxs in enumerate(layout):
            for k, idx in enumerate(idxs):
                hid[idx] = (b << 16) | ((k + 1) << 5)
        self._hids = hid
        return layout, hid

    def resolve(self, v):
        if isinstance(v, tuple) and v and v[0] == "ref":
            return self._hids[v[1]]
        return v

    def chunks(self, layout):
        out = []
        for b, idxs in enumerate(layout):
            if b == 0:
                head_len = 12
            elif b >= 8 and (b - 8) % 128 == 0:
                head_len = 66
            else:
                head_len = 2
            body = bytearray(head_len)
            offs = []
            for idx in idxs:
                offs.append(len(body))
                body += self.items[idx]
            offs.append(len(body))
            if len(body) % 2:
                body += b"\0"
            ibhnpm = len(body)
            body += struct.pack("<HH", len(idxs), 0) + b"".join(struct.pack("<H", o) for o in offs)
            if b == 0:
                struct.pack_into("<HBBI", body, 0, ibhnpm, 0xEC, self.client_sig, self.resolve(self.user_root))
                # rgbFillLevel left 0
            else:
                struct.pack_into("<H", body, 0, ibhnpm)
            assert len(body) <= BLOCK_DATA, len(body)
            out.append(bytes(body))
        return out


def finalize_heap(heap, patchers=()):
    """Two-phase build: layout gives HIDs, then patchers rewrite items that hold HIDs."""
    layout, hids = heap.build()
    for fn in patchers:
        fn(heap)
    return heap.chunks(layout)


# ---------------------------------------------------------------- BTH on heap
def bth(heap, cb_key, cb_ent, records, fanout=None):
    """records: list of (key_bytes, data_bytes) sorted by key. Returns BTH header ref.
    Items that contain HIDs are stored as lazily-patched placeholders."""
    rec_size = cb_key + cb_ent
    per = fanout or max(1, MAX_ALLOC // rec_size)
    if not records:
        return heap.alloc_lazy(lambda h: struct.pack("<BBBBI", 0xB5, cb_key, cb_ent, 0, 0))
    level = []
    for i in range(0, len(records), per):
        grp = records[i:i + per]
        ref = heap.alloc(b"".join(k + d for k, d in grp))
        level.append((grp[0][0], ref))
    levels = 0
    idx_per = fanout or max(1, MAX_ALLOC // (cb_key + 4))
    while len(level) > 1:
        nxt = []
        for i in range(0, len(level), idx_per):
            grp = level[i:i + idx_per]
            ref = heap.alloc_lazy(lambda h, grp=grp: b"".join(k + struct.pack("<I", h.resolve(r)) for k, r in grp),
                                  size=len(grp) * (cb_key + 4))
            nxt.append((grp[0][0], ref))
        level = nxt
        levels += 1
    root = level[0][1]
    return heap.alloc_lazy(lambda h: struct.pack("<BBBBI", 0xB5, cb_key, cb_ent, levels, h.resolve(root)), size=8)


def _alloc_lazy(self, fn, size=8):
    ref = self.alloc(b"\0" * size)
    self.lazy = getattr(self, "lazy", [])
    self.lazy.append((ref[1], fn))
    return ref


Heap.alloc_lazy = _alloc_lazy


def build_heap(heap):
    layout, _ = heap.build()
    for idx, fn in getattr(heap, "lazy", []):
        data = fn(heap)
        assert len(data) == len(heap.items[idx]), (len(data), len(heap.items[idx]))
        heap.items[idx] = data
    return heap.chunks(layout)


# ---------------------------------------------------------------- PC and TC
def make_pc(node, props, bth_fanout=None, block_budget=BLOCK_DATA):
    """props: list of (prop_id, ptype, value). Fills node.chunks / subnodes."""
    heap = Heap(0xBC, block_budget)
    recs = []
    for pid, ptype, value in sorted(props, key=lambda p: p[0]):
        raw = encode_value(ptype, value)
        if ptype in FIXED and FIXED[ptype] <= 4:
            v = raw + b"\0" * (4 - len(raw))
        elif len(raw) <= MAX_ALLOC and len(raw) > 0:
            v = heap.alloc(raw)
        elif len(raw) == 0:
            v = 0                                   # empty variable value: HNID 0
        else:
            v = node.add_subnode_data(raw)
        recs.append((pid, ptype, v))
    # record data may contain refs -> lazy leaf
    rec_size = 8
    per = bth_fanout or MAX_ALLOC // rec_size
    leaves = []
    for i in range(0, len(recs), per):
        grp = recs[i:i + per]

        def mk(h, grp=grp):
            out = b""
            for pid, ptype, v in grp:
                vb = v if isinstance(v, bytes) else struct.pack("<I", h.resolve(v))
                out += struct.pack("<HH", pid, ptype) + vb
            return out
        leaves.append((struct.pack("<H", grp[0][0]), heap.alloc_lazy(mk, size=len(grp) * 8)))
    levels = 0
    level = leaves
    idx_per = bth_fanout or MAX_ALLOC // 6
    while len(level) > 1:
        nxt = []
        for i in range(0, len(level), idx_per):
            grp = level[i:i + idx_per]
            ref = heap.alloc_lazy(lambda h, grp=grp: b"".join(k + struct.pack("<I", h.resolve(r)) for k, r in grp),
                                  size=len(grp) * 6)
            nxt.append((grp[0][0], ref))
        level = nxt
        levels += 1
    root = level[0][1] if level else None
    hdr = heap.alloc_lazy(lambda h: struct.pack("<BBBBI", 0xB5, 2, 6, levels, h.resolve(root) if root else 0), size=8)
    heap.user_root = hdr
    node.chunks = build_heap(heap)


def make_tc(node, columns, rows, bth_fanout=None, block_budget=BLOCK_DATA, matrix_in_subnode=None):
    """columns: list of (prop_id, ptype) excluding row id/ver. rows: list of (row_id, {prop_id: value}).
    PidTagLtpRowId (0x67F2) and PidTagLtpRowVer (0x67F3) are added automatically."""
    heap = Heap(0x7C, block_budget)
    cols = [(0x67F2, PT_I32), (0x67F3, PT_I32)] + [c for c in columns if c[0] not in (0x67F2, 0x67F3)]
    width = {}
    for pid, pt in cols:
        width[pid] = FIXED.get(pt, 4) if FIXED.get(pt, 4) != 1 or pt == PT_BOOL else 1
    # groups: 8/4 bytes, then 2, then 1
    off = 8
    desc = {0x67F2: (0, 4, 0), 0x67F3: (4, 4, 1)}
    bit = 2
    others = cols[2:]
    for want in (8, 4, 2, 1):
        for pid, pt in others:
            w = FIXED[pt] if pt in FIXED else 4
            if w == want:
                desc[pid] = (off, w, bit)
                off += w
                bit += 1
            if want == 4 and w == 4:
                pass
        if want == 4:
            end4 = off
        if want == 2:
            end2 = off
        if want == 1:
            end1 = off
    ceb = (len(cols) + 7) // 8
    rowsize = off + ceb
    rgib = (end4, end2, end1, rowsize)
    ptypes = dict(cols)
    # rows
    row_bytes = []
    for rid, vals in rows:
        r = bytearray(rowsize)
        cebb = bytearray(ceb)
        allv = dict(vals)
        allv[0x67F2] = rid
        allv.setdefault(0x67F3, 1)
        for pid, value in allv.items():
            if pid not in desc or value is None:
                continue
            o, w, b = desc[pid]
            pt = ptypes[pid]
            raw = encode_value(pt, value)
            if pt in FIXED:
                r[o:o + w] = raw[:w]
            else:
                if len(raw) == 0:
                    hn = 0
                elif len(raw) <= MAX_ALLOC:
                    hn = heap.alloc(raw)
                else:
                    hn = node.add_subnode_data(raw)
                r[o:o + 4] = b"\0\0\0\0"
                if isinstance(hn, tuple):
                    row_bytes_ref = (len(row_bytes), o, hn)
                    heap.pending = getattr(heap, "pending", []) + [row_bytes_ref]
                else:
                    struct.pack_into("<I", r, o, hn)
            cebb[b // 8] |= 1 << (7 - (b % 8))
        r[off:off + ceb] = cebb
        row_bytes.append(r)
    # row index BTH (key rowid, data row index), sorted by row id
    idx_recs = sorted((struct.pack("<I", rid), struct.pack("<I", i)) for i, (rid, _) in enumerate(rows))
    rowidx_hdr = bth(heap, 4, 4, idx_recs, fanout=bth_fanout)
    # row matrix
    matrix_ref = 0
    total = rowsize * len(rows)
    if rows:
        use_sub = matrix_in_subnode if matrix_in_subnode is not None else total > MAX_ALLOC
        if not use_sub:
            matrix_ref = heap.alloc(b"\0" * total)          # filled after layout (rows hold HIDs)
        else:
            per_block = BLOCK_DATA // rowsize
            sn = Node(node.new_subnode_nid())
            node.subnodes[sn.nid] = sn
            matrix_ref = sn.nid
            heap.matrix_subnode = (sn, per_block)
    tcinfo_size = 22 + 8 * len(cols)

    def mk_tcinfo(h):
        out = struct.pack("<BB4HIII", 0x7C, len(cols), *rgib, h.resolve(rowidx_hdr),
                          h.resolve(matrix_ref) if isinstance(matrix_ref, tuple) else matrix_ref, 0)
        for pid, pt in sorted(cols, key=lambda c: (c[0] << 16) | c[1]):
            o, w, b = desc[pid]
            out += struct.pack("<IHBB", (pid << 16) | pt, o, w if pt in FIXED else 4, b)
        return out
    heap.user_root = heap.alloc_lazy(mk_tcinfo, size=tcinfo_size)
    layout, _ = heap.build()
    for idx, fn in getattr(heap, "lazy", []):
        heap.items[idx] = fn(heap)
    for ri, o, ref in getattr(heap, "pending", []):
        struct.pack_into("<I", row_bytes[ri], o, heap.resolve(ref))
    if rows and isinstance(matrix_ref, tuple):
        heap.items[matrix_ref[1]] = b"".join(bytes(r) for r in row_bytes)
    elif rows:
        sn, per_block = heap.matrix_subnode
        chunks = []
        for i in range(0, len(row_bytes), per_block):
            c = b"".join(bytes(r) for r in row_bytes[i:i + per_block])
            if i + per_block < len(row_bytes):
                c += b"\0" * (BLOCK_DATA - len(c))
            chunks.append(c)
        sn.chunks = chunks
    node.chunks = heap.chunks(layout)
    return desc


# ---------------------------------------------------------------- the PST model
HIER_COLS = [(0x3001, PT_STR), (0x3602, PT_I32), (0x3603, PT_I32), (0x360A, PT_BOOL), (0x3613, PT_STR)]
CONT_COLS = [(0x001A, PT_STR), (0x0037, PT_STR), (0x0039, PT_TIME), (0x0042, PT_STR),
             (0x0E06, PT_TIME), (0x0E07, PT_I32), (0x0E08, PT_I32), (0x0E17, PT_I32), (0x3008, PT_TIME)]


class Message:
    def __init__(self, subject, delivered=None, submitted=None, msg_id=None, cls="IPM.Note",
                 sender_name="", sender_email="", size=1000, extra_props=None,
                 str8=False, prefix_len=0, size_i8=False, delivered_raw=None):
        self.subject, self.delivered, self.submitted = subject, delivered, submitted
        self.msg_id, self.cls = msg_id, cls
        self.sender_name, self.sender_email, self.size = sender_name, sender_email, size
        self.extra_props = extra_props or []
        self.str8 = str8                  # write class/subject/id as PT_STRING8
        self.prefix_len = prefix_len      # store subject as U+0001 + chr(prefix_len) + subject (Outlook style)
        self.size_i8 = size_i8            # write 0x0E08 as PT_I8 instead of PT_LONG
        self.delivered_raw = delivered_raw  # raw FILETIME for 0x0E06 (model date stays None)
        self.nid = None
        self.corrupt = None       # 'crc' to damage this message's data block


class Folder:
    def __init__(self, name, container_class="IPF.Note", search=False, link_nid=None):
        self.name, self.container_class, self.search = name, container_class, search
        self.children, self.messages = [], []
        self.nid = link_nid
        self.link = link_nid is not None     # a hierarchy row pointing at an existing folder (cycle tests)

    def folder(self, name, **kw):
        f = Folder(name, **kw)
        self.children.append(f)
        return f

    def add(self, *msgs):
        self.messages.extend(msgs)
        return self


class Pst:
    def __init__(self, display_name="Test PST", crypt=1, nbt_fanout=None, bbt_fanout=None,
                 sl_fanout=None, bth_fanout=None, heap_budget=BLOCK_DATA, matrix_in_subnode=None,
                 x_fanout=None, nid_high_junk=False):
        self.display_name, self.crypt = display_name, crypt
        self.nbt_fanout, self.bbt_fanout, self.sl_fanout = nbt_fanout, bbt_fanout, sl_fanout
        self.bth_fanout, self.heap_budget, self.matrix_in_subnode = bth_fanout, heap_budget, matrix_in_subnode
        self.x_fanout = x_fanout
        # Outlook leaves junk in the high 32 bits of SLENTRY/SIENTRY nid (only the low 32 bits are the NID).
        # Descending junk also breaks any reader that sorts or compares on all 64 bits.
        self.nid_high_junk = nid_high_junk
        self.ipm = Folder("Top of Personal Folders")
        self.deleted = self.ipm.folder("Deleted Items")
        self.uid = bytes(range(0x10, 0x20))
        self.hooks = []      # callables(bytearray, info) applied after writing (corruption)

    # ------------------------------------------------------------ nodes
    def _nodes(self):
        nodes = {}
        # nidIndex counters; folder indexes 0x401-0x403 are the mandatory IPM, Search Root, Deleted Items
        counters = {NT_FOLDER: 0x403, NT_SEARCH_FOLDER: 0x4000, NT_MESSAGE: 0x10000}

        def alloc(nt):
            counters[nt] += 1
            return nid(counters[nt], nt)

        def eid(n):
            return b"\0\0\0\0" + self.uid + struct.pack("<I", n)

        ROOT, IPM, SEARCH, DELETED = 0x122, 0x8022, 0x8042, 0x8062
        self.ipm.nid, self.deleted.nid = IPM, DELETED
        # message store
        n = Node(0x21)
        make_pc(n, [(0x0FF9, PT_BIN, self.uid), (0x3001, PT_STR, self.display_name),
                    (0x35E0, PT_BIN, eid(IPM)), (0x35E3, PT_BIN, eid(DELETED)), (0x35E7, PT_BIN, eid(SEARCH)),
                    (0x6633, PT_BOOL, True)], self.bth_fanout)
        nodes[n.nid] = n
        n = Node(0x61)
        make_pc(n, [(0x0001, PT_I32, 251), (0x0002, PT_BIN, b""), (0x0003, PT_BIN, b""), (0x0004, PT_BIN, b"")])
        nodes[n.nid] = n
        for special in (0x1E1, 0x201):
            n = Node(special)
            n.chunks = [b""]
            nodes[special] = n
        for tnid, cols in ((0x60D, HIER_COLS), (0x60E, CONT_COLS), (0x60F, [(0x001A, PT_STR), (0x3008, PT_TIME)]),
                           (0x610, CONT_COLS), (0x692, [(0x3001, PT_STR), (0x0C15, PT_I32)]),
                           (0x671, [(0x3704, PT_STR), (0x0E20, PT_I32)])):
            n = Node(tnid)
            make_tc(n, cols, [])
            nodes[tnid] = n
        # spam search folder
        n = Node(0x2223, 0x8042)
        make_pc(n, [(0x3001, PT_STR, "SPAM Search Folder 2"), (0x3602, PT_I32, 0), (0x3603, PT_I32, 0),
                    (0x360A, PT_BOOL, False)])
        nodes[n.nid] = n

        # assign nids to user folders/messages
        def assign(f):
            for c in f.children:
                if c.link:
                    continue
                if c.nid is None:
                    c.nid = alloc(NT_SEARCH_FOLDER if c.search else NT_FOLDER)
                assign(c)
            for m in f.messages:
                m.nid = alloc(NT_MESSAGE)
        assign(self.ipm)
        self.counters = counters

        def folder_nodes(f, parent, name):
            idx = f.nid >> 5
            pc = Node(f.nid, parent)
            make_pc(pc, [(0x3001, PT_STR, name), (0x3602, PT_I32, len(f.messages)), (0x3603, PT_I32, 0),
                         (0x360A, PT_BOOL, bool(f.children)), (0x3613, PT_STR, f.container_class)],
                    self.bth_fanout, self.heap_budget)
            nodes[pc.nid] = pc
            if f.search:
                return
            hier = Node(nid(idx, NT_HIER), parent)
            make_tc(hier, HIER_COLS, [(c.nid, {0x3001: c.name, 0x3602: len(c.messages), 0x3603: 0,
                                               0x360A: bool(c.children), 0x3613: c.container_class})
                                      for c in f.children], self.bth_fanout, self.heap_budget, self.matrix_in_subnode)
            nodes[hier.nid] = hier
            cont = Node(nid(idx, NT_CONTENTS), parent)
            make_tc(cont, CONT_COLS, [(m.nid, {0x001A: m.cls, 0x0037: m.subject, 0x0039: m.submitted,
                                               0x0042: m.sender_name, 0x0E06: m.delivered, 0x0E07: 1,
                                               0x0E08: m.size, 0x0E17: 0, 0x3008: m.delivered or m.submitted})
                                      for m in f.messages], self.bth_fanout, self.heap_budget, self.matrix_in_subnode)
            nodes[cont.nid] = cont
            assoc = Node(nid(idx, NT_ASSOC), parent)
            make_tc(assoc, [(0x001A, PT_STR), (0x3008, PT_TIME)], [])
            nodes[assoc.nid] = assoc
            for m in f.messages:
                st = PT_STR8 if m.str8 else PT_STR
                props = [(0x001A, st, m.cls), (0x0E07, PT_I32, 1),
                         (0x0E08, PT_I64, m.size) if m.size_i8 else (0x0E08, PT_I32, m.size),
                         (0x0E17, PT_I32, 0), (0x300B, PT_BIN, struct.pack("<I", m.nid) * 4)]
                t = m.delivered or m.submitted
                if t:
                    props += [(0x3007, PT_TIME, t), (0x3008, PT_TIME, t)]
                if m.subject is not None:
                    subj = (chr(1) + chr(m.prefix_len) + m.subject) if m.prefix_len else m.subject
                    props.append((0x0037, st, subj))
                if m.delivered:
                    props.append((0x0E06, PT_TIME, m.delivered))
                elif m.delivered_raw is not None:
                    props.append((0x0E06, PT_TIME, m.delivered_raw))
                if m.submitted:
                    props.append((0x0039, PT_TIME, m.submitted))
                if m.msg_id:
                    props.append((0x1035, st, m.msg_id))
                if m.sender_name:
                    props.append((0x0C1A, PT_STR, m.sender_name))
                if m.sender_email:
                    props.append((0x0C1F, PT_STR, m.sender_email))
                props += m.extra_props
                mn = Node(m.nid, f.nid)
                make_pc(mn, props, self.bth_fanout, self.heap_budget)
                nodes[mn.nid] = mn
            for c in f.children:
                if not c.link:
                    folder_nodes(c, f.nid, c.name)

        # root folder (0x122): children IPM subtree + search root
        root = Node(ROOT, ROOT)
        make_pc(root, [(0x3001, PT_STR, ""), (0x3602, PT_I32, 0), (0x3603, PT_I32, 0), (0x360A, PT_BOOL, True)])
        nodes[ROOT] = root
        rh = Node(nid(ROOT >> 5, NT_HIER), ROOT)
        make_tc(rh, HIER_COLS, [(IPM, {0x3001: self.ipm.name, 0x3602: 0, 0x3603: 0, 0x360A: True}),
                                (SEARCH, {0x3001: "Search Root", 0x3602: 0, 0x3603: 0, 0x360A: False})])
        nodes[rh.nid] = rh
        for nt in (NT_CONTENTS, NT_ASSOC):
            t = Node(nid(ROOT >> 5, nt), ROOT)
            make_tc(t, CONT_COLS if nt == NT_CONTENTS else [(0x001A, PT_STR)], [])
            nodes[t.nid] = t
        sr = Folder("Search Root")
        sr.nid = SEARCH
        folder_nodes(sr, ROOT, "Search Root")
        folder_nodes(self.ipm, ROOT, self.ipm.name)
        return nodes

    # ------------------------------------------------------------ file writer
    def build(self):
        nodes = self._nodes()
        buf = bytearray(0x4600)
        amaps = [0x4400]
        state = {"bid": 4, "pbid": 1}
        bbt = []                       # (bid, ib, cb)
        damaged = {}                   # nid -> data block bid to damage

        AMAP_SPAN = 253952

        def alloc(size, align):
            pos = len(buf)
            while True:
                pos = (pos + align - 1) // align * align
                # skip AMap pages
                k = (pos - 0x4400) // AMAP_SPAN
                amap_at = 0x4400 + k * AMAP_SPAN
                nxt = amap_at + AMAP_SPAN
                if pos < amap_at + 512:
                    pos = amap_at + 512
                    continue
                if pos + size > nxt:
                    pos = nxt + 512
                    if nxt not in amaps:
                        amaps.append(nxt)
                    continue
                break
            if pos > len(buf):
                buf.extend(b"\0" * (pos - len(buf)))
            for a in amaps:
                if a + 512 > len(buf):
                    buf.extend(b"\0" * (a + 512 - len(buf)))
            if pos + size > len(buf):
                buf.extend(b"\0" * (pos + size - len(buf)))
            return pos

        def new_bid(internal):
            b = state["bid"] | (2 if internal else 0)
            state["bid"] += 4
            return b

        def write_block(payload, internal):
            bid = new_bid(internal)
            stored = payload
            if not internal and self.crypt == 1:
                stored = permute_encode(payload)
            elif not internal and self.crypt == 2:
                stored = cyclic(payload, bid & 0xFFFFFFFF)
            size = (len(stored) + 16 + 63) // 64 * 64
            ib = alloc(size, 64)
            buf[ib:ib + len(stored)] = stored
            struct.pack_into("<HHIQ", buf, ib + size - 16, len(stored), sig(ib, bid), crc(stored), bid)
            bbt.append((bid, ib, len(stored)))
            return bid

        def write_tree(chunks):
            if len(chunks) == 1:
                return write_block(chunks[0], False)
            bids = [write_block(c, False) for c in chunks]
            total = sum(len(c) for c in chunks)
            per = self.x_fanout or (BLOCK_DATA - 8) // 8
            if len(bids) <= per:
                return write_block(struct.pack("<BBHI", 1, 1, len(bids), total) +
                                   b"".join(struct.pack("<Q", b) for b in bids), True)
            xb = []
            for i in range(0, len(bids), per):
                grp = bids[i:i + per]
                sz = sum(len(c) for c in chunks[i:i + per])
                xb.append(write_block(struct.pack("<BBHI", 1, 1, len(grp), sz) +
                                      b"".join(struct.pack("<Q", b) for b in grp), True))
            assert len(xb) <= (BLOCK_DATA - 8) // 8
            return write_block(struct.pack("<BBHI", 1, 2, len(xb), total) +
                               b"".join(struct.pack("<Q", b) for b in xb), True)

        def write_subtree(subnodes):
            if not subnodes:
                return 0
            ents = []
            for snid in sorted(subnodes):
                sn = subnodes[snid]
                ents.append((snid, write_tree(sn.chunks), write_subtree(sn.subnodes)))
            per = self.sl_fanout or (BLOCK_DATA - 8) // 24
            if self.nid_high_junk:
                ents = [((0xFFFF - i) << 32 | e[0], e[1], e[2]) for i, e in enumerate(ents)]
            sls = []
            for i in range(0, len(ents), per):
                grp = ents[i:i + per]
                sls.append((grp[0][0], write_block(struct.pack("<BBHI", 2, 0, len(grp), 0) +
                                                   b"".join(struct.pack("<QQQ", *e) for e in grp), True)))
            if len(sls) == 1:
                return sls[0][1]
            assert len(sls) <= (BLOCK_DATA - 8) // 16
            if self.nid_high_junk:
                sls = [((0x7FFF - i) << 32 | (k & 0xFFFFFFFF), b) for i, (k, b) in enumerate(sls)]
            return write_block(struct.pack("<BBHI", 2, 1, len(sls), 0) +
                               b"".join(struct.pack("<QQ", *e) for e in sls), True)

        nbt = []
        for n in sorted(nodes):
            node = nodes[n]
            bid_data = write_tree(node.chunks)
            bid_sub = write_subtree(node.subnodes)
            nbt.append((n, bid_data, bid_sub, node.parent))
            self.node_bids = getattr(self, "node_bids", {})
            self.node_bids[n] = bid_data

        def write_page(entries_bytes, cent, cbent, clevel, ptype, cmax):
            ib = alloc(512, 512)
            bid = state["pbid"]
            state["pbid"] += 1
            page = bytearray(512)
            page[0:len(entries_bytes)] = entries_bytes
            struct.pack_into("<BBBBI", page, 488, cent, cmax, cbent, clevel, 0)
            struct.pack_into("<BBHIQ", page, 496, ptype, ptype, sig(ib, bid), crc(bytes(page[:496])), bid)
            buf[ib:ib + 512] = page
            return bid, ib

        def write_btree(leaf_entries, leaf_cb, ptype, fanout):
            leaf_max = 488 // leaf_cb
            per = min(fanout or leaf_max, leaf_max)
            level = []
            for i in range(0, len(leaf_entries), per):
                grp = leaf_entries[i:i + per]
                bid, ib = write_page(b"".join(e for _, e in grp), len(grp), leaf_cb, 0, ptype, leaf_max)
                level.append((grp[0][0], bid, ib))
            clevel = 0
            imax = 488 // 24
            iper = min(fanout or imax, imax)
            while len(level) > 1:
                clevel += 1
                nxt = []
                for i in range(0, len(level), iper):
                    grp = level[i:i + iper]
                    bid, ib = write_page(b"".join(struct.pack("<QQQ", k, b, o) for k, b, o in grp),
                                         len(grp), 24, clevel, ptype, imax)
                    nxt.append((grp[0][0], bid, ib))
                level = nxt
            return level[0][1], level[0][2]

        nbt_entries = [(n, struct.pack("<QQQII", n, d, s, p, 0)) for n, d, s, p in nbt]
        nbt_root = write_btree(nbt_entries, 32, 0x81, self.nbt_fanout)
        bbt_entries = [(b, struct.pack("<QQHHI", b, ib, cb, 2, 0)) for b, ib, cb in sorted(bbt)]
        bbt_root = write_btree(bbt_entries, 24, 0x80, self.bbt_fanout)

        eof = len(buf)
        # AMap pages
        amaps.sort()
        free = 0
        for a in amaps:
            bits = bytearray(496)
            for unit in range(496 * 8):
                start = a + unit * 64
                if start < eof:
                    bits[unit // 8] |= 1 << (unit % 8)
                else:
                    free += 64
            page = bytearray(512)
            page[:496] = bits
            struct.pack_into("<BBHIQ", page, 496, 0x84, 0x84, 0, crc(bytes(page[:496])), a)
            buf[a:a + 512] = page
        # header
        h = bytearray(564)
        h[0:4] = b"!BDN"
        struct.pack_into("<HHHBB", h, 8, 0x4D53, 23, 19, 1, 1)
        struct.pack_into("<Q", h, 0x20, state["pbid"])
        struct.pack_into("<I", h, 0x28, 1)
        rgnid = [0x400] * 32
        rgnid[NT_FOLDER] = self.counters[NT_FOLDER] + 1
        rgnid[NT_SEARCH_FOLDER] = self.counters[NT_SEARCH_FOLDER] + 1
        rgnid[NT_MESSAGE] = self.counters[NT_MESSAGE] + 1
        rgnid[8] = 0x8000
        struct.pack_into("<32I", h, 0x2C, *rgnid)
        struct.pack_into("<IQQQQQQQQBBH", h, 0xB4, 0, eof, amaps[-1], free, 0,
                         nbt_root[0], nbt_root[1], bbt_root[0], bbt_root[1], 2, 0, 0)
        h[0x100:0x200] = b"\xFF" * 256
        h[0x200] = 0x80
        h[0x201] = self.crypt
        struct.pack_into("<Q", h, 0x204, state["bid"])
        struct.pack_into("<I", h, 0x04, crc(bytes(h[8:8 + 471])))
        struct.pack_into("<I", h, 0x20C, crc(bytes(h[8:8 + 516])))
        buf[0:564] = h
        self.bbt = {b: (ib, cb) for b, ib, cb in bbt}
        for hook in self.hooks:
            hook(buf, self)
        return bytes(buf)


# ---------------------------------------------------------------- self-test
def _selftest():
    # CRC against the MS-PST 3.2 sample header (dwCRCFull 0x1FD283D6, dwCRCPartial 0x379AA90E)
    rows = {
        0x00: "21 42 44 4E 0E A9 9A 37 53 4D 17 00 13 00 01 01",
        0x10: "5C 07 00 00 D0 7B 99 0B 04 00 00 00 01 00 00 00",
        0x20: "54 02 00 00 00 00 00 00 45 00 00 00 00 04 00 00",
        0x30: "00 04 00 00 04 04 00 00 00 40 00 00 02 00 01 00",
        0x40: "04 04 00 00 00 04 00 00 00 04 00 00 00 80 00 00",
        0x50: "00 04 00 00 00 04 00 00 00 04 00 00 00 04 00 00",
        0x60: "04 04 00 00 04 04 00 00 04 04 00 00 00 04 00 00",
        0x70: "00 04 00 00 00 04 00 00 00 04 00 00 00 04 00 00",
        0x80: "00 04 00 00 00 04 00 00 00 04 00 00 00 04 00 00",
        0x90: "00 04 00 00 00 04 00 00 00 04 00 00 00 04 00 00",
        0xA0: "00 04 00 00 00 04 00 00 0F 04 00 00 00 00 00 00",
        0xB0: "00 00 00 00 00 00 00 00 00 24 9F 00 00 00 00 00",
        0xC0: "00 44 9B 00 00 00 00 00 40 F2 12 00 00 00 00 00",
        0xD0: "00 00 00 00 00 00 00 00 4B 02 00 00 00 00 00 00",
        0xE0: "00 52 90 00 00 00 00 00 53 02 00 00 00 00 00 00",
        0xF0: "00 0A 90 00 00 00 00 00 02 00 00 00 00 00 00 00",
        0x200: "80 01 00 00 34 14 00 00 00 00 00 00 D6 83 D2 1F",
    }
    h = bytearray(b"\xFF" * 0x234)
    h[0x210:] = b"\0" * (0x234 - 0x210)
    for off, hx in rows.items():
        b = bytes.fromhex(hx)
        h[off:off + len(b)] = b
    assert crc(bytes(h[8:8 + 516])) == 0x1FD283D6, hex(crc(bytes(h[8:8 + 516])))
    assert crc(bytes(h[8:8 + 471])) == 0x379AA90E, hex(crc(bytes(h[8:8 + 471])))
    data = bytes(range(256)) * 3
    assert permute_decode(permute_encode(data)) == data
    assert cyclic(cyclic(data, 0x12345678), 0x12345678) == data, "CryptCyclic is not its own inverse"
    print("pstgen self-test ok")


if __name__ == "__main__":
    _selftest()
