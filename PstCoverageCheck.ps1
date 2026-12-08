# PST Coverage Check 0.1.0. Dot-source to load the offline testable functions.
# No param block: manual parsing gives the same fixed usage errors in both shells.

function Initialize-PstCcReader {
    if ($null -ne ('PstCc010.Reader' -as [type])) { return }
    $source = @'
using System;
using System.IO;
using System.Text;
using System.Globalization;
using System.Collections.Generic;
using System.Collections;
using System.Net;
using System.Threading;

namespace PstCc010 {
    public sealed class Mail {
        public string Id = "", Subject = "", Folder = "", From = "";
        public DateTime? Time;
        public bool Used;
        public bool IsMail = true;
        public string Bucket = "";
        public int Sequence;
        public int FolderIndex = -1;
    }
    public sealed class Folder {
        public string Path;
        public long Items, MailItems, Unreadable;
        public SortedDictionary<string,long> Years = new SortedDictionary<string,long>(StringComparer.Ordinal);
        public SortedDictionary<string,long> Classes = new SortedDictionary<string,long>(StringComparer.Ordinal);
    }
    public sealed class Inventory {
        public string Error = "", UnsupportedReason = "", Encryption = "none", DisplayName = "";
        public List<string> DamageReasons = new List<string>();
        public string DamageReason { get { return String.Join("; ",DamageReasons.ToArray()); } }
        public bool Damaged, Limited;
        public long Size, Items, MailItems, Unreadable;
        public DateTime? Oldest, Newest;
        public DateTime LastWriteUtc = DateTime.MaxValue;
        public List<Folder> Folders = new List<Folder>();
        public List<Mail> Mail = new List<Mail>();
    }
    public sealed class Comparison {
        public long InPst, Missing, AfterExport, OnlyInPst;
        public bool Cached;
        public List<Mail> MissingList = new List<Mail>();
    }
    public static class Matching {
        public static string NormalizeId(string s) {
            s = (s ?? "").Trim();
            if (s.Length >= 2 && s[0] == '<' && s[s.Length-1] == '>') s = s.Substring(1,s.Length-2).Trim();
            return s.ToLowerInvariant();
        }
        public static string Fallback(Mail m) {
            if (!m.Time.HasValue) return null;
            return (m.Subject ?? "").Trim().ToLowerInvariant() + "\0" +
                (m.Time.Value.ToUniversalTime().Ticks / TimeSpan.TicksPerSecond).ToString(CultureInfo.InvariantCulture);
        }
        static void Enqueue(Dictionary<string,Queue<Mail>> d, string k, Mail m) {
            if (String.IsNullOrEmpty(k)) return;
            Queue<Mail> q;
            if (!d.TryGetValue(k,out q)) { q = new Queue<Mail>(); d.Add(k,q); }
            q.Enqueue(m);
        }
        static Mail Take(Dictionary<string,Queue<Mail>> d, string k) {
            Queue<Mail> q;
            if (k == null || !d.TryGetValue(k,out q)) return null;
            while (q.Count > 0) { Mail m = q.Dequeue(); if (!m.Used) return m; }
            return null;
        }
        static long T(Mail m) { return m.Time.HasValue ? m.Time.Value.ToUniversalTime().Ticks : 0; }
        public static Comparison Compare(List<Mail> pst, List<Mail> box) {
            return Compare(pst,box,DateTime.MaxValue);
        }
        public static Comparison Compare(List<Mail> pst, List<Mail> box, DateTime lastWriteUtc) {
            Comparison r = new Comparison();
            Dictionary<string,Queue<Mail>> ids = new Dictionary<string,Queue<Mail>>(StringComparer.Ordinal);
            Dictionary<string,Queue<Mail>> noId = new Dictionary<string,Queue<Mail>>(StringComparer.Ordinal);
            Dictionary<string,Queue<Mail>> withId = new Dictionary<string,Queue<Mail>>(StringComparer.Ordinal);
            long oldest = Int64.MaxValue, newest = 0;
            long exportLimit = lastWriteUtc.Ticks > DateTime.MaxValue.Ticks-TimeSpan.TicksPerDay ?
                DateTime.MaxValue.Ticks : lastWriteUtc.Ticks+TimeSpan.TicksPerDay;
            foreach (Mail m in pst) {
                m.Used = false; m.Id = NormalizeId(m.Id);
                Enqueue(ids,m.Id,m);
                if (m.IsMail && m.Time.HasValue) {
                    oldest = Math.Min(oldest,T(m));
                    if (T(m)<=exportLimit) newest = Math.Max(newest,T(m));
                }
            }
            int seq = 0;
            foreach (Mail m in box) {
                m.Used = false; m.Bucket = ""; m.Sequence = seq++; m.Id = NormalizeId(m.Id);
                Mail p = m.Id.Length == 0 ? null : Take(ids,m.Id);
                if (p != null) { p.Used = true; m.Used = true; }
            }
            foreach (Mail m in pst) if (!m.Used) Enqueue(m.Id.Length == 0 ? noId : withId,Fallback(m),m);
            List<Mail> order = new List<Mail>(box);
            order.Sort(delegate(Mail a, Mail b) {
                int c = T(a).CompareTo(T(b));
                if (c == 0) c = StringComparer.Ordinal.Compare(a.Folder,b.Folder);
                if (c == 0) c = StringComparer.Ordinal.Compare(a.Subject,b.Subject);
                return c == 0 ? a.Sequence.CompareTo(b.Sequence) : c;
            });
            foreach (Mail m in order) if (!m.Used) {
                string k = Fallback(m); Mail p = Take(noId,k);
                if (p == null && m.Id.Length == 0) p = Take(withId,k);
                if (p != null) { p.Used = true; m.Used = true; }
            }
            r.Cached = true;
            foreach (Mail m in box) {
                if (m.Used) { m.Bucket = "in_pst"; r.InPst++; }
                else if (newest != 0 && T(m) > newest) { m.Bucket = "after_export"; r.AfterExport++; }
                else {
                    m.Bucket = "missing"; r.Missing++; r.MissingList.Add(m);
                    if (!m.Time.HasValue || T(m) >= oldest || oldest == Int64.MaxValue) r.Cached = false;
                }
            }
            r.Cached = r.Cached && r.Missing > 0;
            foreach (Mail m in pst) if (m.IsMail && !m.Used) r.OnlyInPst++;
            r.MissingList.Sort(delegate(Mail a, Mail b) {
                int c = T(b).CompareTo(T(a)); return c == 0 ? a.Sequence.CompareTo(b.Sequence) : c;
            });
            return r;
        }
    }
    // Abort also bounds slow response bodies, beyond HttpWebRequest's initial timeout.
#pragma warning disable
    public sealed class RequestDeadline : IDisposable {
        readonly Timer timer;
        public RequestDeadline(WebRequest request,int milliseconds) {
            timer=new Timer(delegate(object state) { try { ((WebRequest)state).Abort(); } catch { } },request,milliseconds,Timeout.Infinite);
        }
        public void Dispose() { timer.Dispose(); }
    }
#pragma warning restore
    // Small JSON reader shared by both shells. Strings never undergo date coercion.
    public sealed class JsonReader {
        readonly string text; int at;
        JsonReader(string value) { text=value; }
        void Space() { while(at<text.Length && (text[at]==' ' || text[at]=='\r' || text[at]=='\n' || text[at]=='\t')) at++; }
        char Next() { if(at>=text.Length) throw new InvalidDataException(); return text[at++]; }
        void Expect(char c) { if(Next()!=c) throw new InvalidDataException(); }
        string ReadString() {
            Expect('"'); StringBuilder b=new StringBuilder();
            while(true) {
                char c=Next(); if(c=='"') return b.ToString();
                if(c<32) throw new InvalidDataException();
                if(c!='\\') { b.Append(c); continue; }
                c=Next();
                switch(c) {
                    case '"': case '\\': case '/': b.Append(c); break;
                    case 'b': b.Append('\b'); break; case 'f': b.Append('\f'); break;
                    case 'n': b.Append('\n'); break; case 'r': b.Append('\r'); break; case 't': b.Append('\t'); break;
                    case 'u':
                        int n;
                        if(at>text.Length-4 || !Int32.TryParse(text.Substring(at,4),NumberStyles.AllowHexSpecifier,CultureInfo.InvariantCulture,out n))
                            throw new InvalidDataException();
                        at+=4; b.Append((char)n); break;
                    default: throw new InvalidDataException();
                }
            }
        }
        object Value(int depth) {
            if(depth>64) throw new InvalidDataException(); Space();
            if(at>=text.Length) throw new InvalidDataException();
            char c=text[at];
            if(c=='"') return ReadString();
            if(c=='{') {
                at++; Hashtable obj=new Hashtable(StringComparer.Ordinal); Space();
                if(at<text.Length && text[at]=='}') { at++; return obj; }
                while(true) {
                    Space(); string key=ReadString(); Space(); Expect(':');
                    if(obj.ContainsKey(key)) throw new InvalidDataException(); obj.Add(key,Value(depth+1)); Space();
                    c=Next(); if(c=='}') return obj; if(c!=',') throw new InvalidDataException();
                }
            }
            if(c=='[') {
                at++; ArrayList items=new ArrayList(); Space();
                if(at<text.Length && text[at]==']') { at++; return items.ToArray(); }
                while(true) {
                    items.Add(Value(depth+1)); Space(); c=Next();
                    if(c==']') return items.ToArray(); if(c!=',') throw new InvalidDataException();
                }
            }
            foreach(string word in new string[] { "true","false","null" }) {
                if(at<=text.Length-word.Length && String.CompareOrdinal(text,at,word,0,word.Length)==0) {
                    at+=word.Length; return word=="null" ? null : (object)(word=="true");
                }
            }
            int start=at;
            if(text[at]=='-') at++;
            if(at>=text.Length || text[at]<'0' || text[at]>'9') throw new InvalidDataException();
            if(text[at]=='0') at++; else while(at<text.Length && text[at]>='0' && text[at]<='9') at++;
            if(at<text.Length && text[at]=='.') { at++; Digits(); }
            if(at<text.Length && (text[at]=='e' || text[at]=='E')) {
                at++; if(at<text.Length && (text[at]=='+' || text[at]=='-')) at++; Digits();
            }
            string number=text.Substring(start,at-start); long integer; double real;
            if(Int64.TryParse(number,NumberStyles.AllowLeadingSign,CultureInfo.InvariantCulture,out integer)) return integer;
            if(!Double.TryParse(number,NumberStyles.Float,CultureInfo.InvariantCulture,out real) || Double.IsInfinity(real)) throw new InvalidDataException();
            return real;
        }
        void Digits() {
            int start=at; while(at<text.Length && text[at]>='0' && text[at]<='9') at++;
            if(start==at) throw new InvalidDataException();
        }
        public static object Parse(string value) {
            if(value==null || value.Length>16777216) throw new InvalidDataException();
            JsonReader r=new JsonReader(value); object result=r.Value(0); r.Space();
            if(r.at!=value.Length) throw new InvalidDataException(); return result;
        }
    }
    // MS-PST 2.2 (NDB), 2.3 (LTP), 2.4 (messaging), 5 (algorithms).
    // All disk reads use subtraction-based range checks before seeking/allocating.
    public sealed class Reader : IDisposable {
        Stream stream;
        long length, operations, operationLimit, itemLimit, scanned, retainedCharacters, decodedBytes, decodedLimit;
        long retainedLimit = 134217728L;
        ulong nbtBid, nbtOffset, bbtBid, bbtOffset;
        int crypt;
        Inventory result = new Inventory();
        Dictionary<ulong,byte[]> pages = new Dictionary<ulong,byte[]>();
        Dictionary<ulong,Block> blocks = new Dictionary<ulong,Block>();
        HashSet<uint> folders = new HashSet<uint>();
        HashSet<uint> messages = new HashSet<uint>();
        DateTime lastProgress = DateTime.UtcNow;
        bool progress;
        const int MaxBlocksPerNode = 1048576, MaxValue = 1048576;
        class LimitException : Exception { }
        sealed class ValueLimitException : LimitException { }
        static void Limit(bool b) { if (!b) throw new LimitException(); }
        sealed class Node { public ulong Data, Sub; }
        sealed class Block { public ulong Bid, Offset; public int Size; }
        sealed class Row { public uint Id, Index; }
        sealed class Prop { public ushort Type; public uint Value; }
        sealed class Heap {
            public Reader R; public Node N; public List<Block> Parts;
            Dictionary<int,byte[]> cache = new Dictionary<int,byte[]>();
            public Heap(Reader r, Node n, int signature) {
                R = r; N = n; Parts = r.DataParts(n.Data);
                byte[] h = Part(0);
                Need(h.Length >= 12 && h[2] == 0xec && h[3] == signature);
            }
            public byte[] Part(int i) {
                Need(i >= 0 && i < Parts.Count);
                byte[] b;
                if (!cache.TryGetValue(i,out b)) {
                    b = R.ReadBlock(Parts[i]);
                    if (cache.Count >= 16) cache.Clear();
                    cache.Add(i,b);
                }
                return b;
            }
            public uint Root { get { return U32(Part(0),4); } }
            public byte[] Hid(uint hid) {
                if (hid == 0) return new byte[0];
                Need((hid & 31) == 0);
                int index = (int)((hid >> 5) & 2047), bi = (int)(hid >> 16);
                byte[] b = Part(bi); int pm = U16(b,0), count = U16(b,pm);
                Need(index > 0 && index <= count && pm >= 2 && pm <= b.Length - 6 - count*2);
                int a = U16(b,pm+4+(index-1)*2), z = U16(b,pm+4+index*2);
                int head = bi == 0 ? 12 : (bi >= 8 && (bi-8)%128 == 0 ? 66 : 2);
                Need(a >= head && z >= a && z <= pm);
                return Slice(b,a,z-a);
            }
            public byte[] Value(uint hnid) {
                if ((hnid & 31) == 0) return Hid(hnid);
                Node n = R.Subnode(N.Sub,hnid);
                List<Block> p = R.DataParts(n.Data);
                long total = 0;
                foreach (Block b in p) { total += b.Size; if(total>MaxValue) throw new ValueLimitException(); }
                byte[] v = new byte[(int)total]; int at = 0;
                foreach (Block b in p) { byte[] a = R.ReadBlock(b); Buffer.BlockCopy(a,0,v,at,a.Length); at += a.Length; }
                return v;
            }
        }
        static void Need(bool b) { if (!b) throw new InvalidDataException(); }
        static ushort U16(byte[] b, int p) { Need(p >= 0 && p <= b.Length-2); return BitConverter.ToUInt16(b,p); }
        static uint U32(byte[] b, int p) { Need(p >= 0 && p <= b.Length-4); return BitConverter.ToUInt32(b,p); }
        static ulong U64(byte[] b, int p) { Need(p >= 0 && p <= b.Length-8); return BitConverter.ToUInt64(b,p); }
        static byte[] Slice(byte[] b,int p,int n) {
            Need(p >= 0 && n >= 0 && p <= b.Length-n);
            byte[] r = new byte[n]; Buffer.BlockCopy(b,p,r,0,n); return r;
        }
        static readonly uint[] CrcTable = MakeCrcTable();
        static uint[] MakeCrcTable() {
            uint[] t = new uint[256];
            for (uint i=0;i<256;i++) { uint c=i; for(int j=0;j<8;j++) c=(c>>1)^((c&1)!=0 ? 0xedb88320U : 0U); t[i]=c; }
            return t;
        }
        public static uint Crc(byte[] b,int p,int n) {
            Need(p >= 0 && n >= 0 && p <= b.Length-n);
            uint c=0; for(int i=p;i<p+n;i++) c=CrcTable[(c^b[i])&255]^(c>>8); return c;
        }
        static readonly byte[] R = new byte[] {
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
162,1,247,46,188,36,104,117,13,254,186,47,181,208,218,61};
        static readonly byte[] S = new byte[] {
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
97,224,198,193,89,171,187,88,222,95,223,96,121,126,178,138};
        static readonly byte[] I = Inverse();
        static byte[] Inverse() { byte[] b=new byte[256]; for(int j=0;j<256;j++) b[R[j]]=(byte)j; return b; }
        // Public pure primitives also allow independent byte-array unit tests.
        public static byte[] Decode(byte[] input,int method,uint key) {
            Need(method >= 0 && method <= 2); byte[] b=(byte[])input.Clone();
            int w=(int)((key^(key>>16))&65535);
            for(int j=0;j<b.Length;j++) {
                if(method==1) b[j]=I[b[j]];
                else if(method==2) {
                    int v=(b[j]+w)&255; v=R[v]; v=(v+(w>>8))&255; v=S[v];
                    v=(v-(w>>8))&255; v=I[v]; b[j]=(byte)((v-w)&255); w=(w+1)&65535;
                }
            }
            return b;
        }
        public static string HeaderStatus(byte[] h) {
            if(h.Length<12 || U32(h,0)!=0x4e444221U || U16(h,8)!=0x4d53) return "NOT_A_PST";
            int ver=U16(h,10);
            if(ver==14 || ver==15 || ver==36 || ver==37) return "PST_UNSUPPORTED";
            if(ver!=23) return "NOT_A_PST";
            if(h.Length>0x201 && h[0x201]>2) return "PST_UNSUPPORTED";
            if(h.Length<564 || Crc(h,8,471)!=U32(h,4)) return "PST_DAMAGED";
            return "";
        }
        Reader(Stream s,bool showProgress) {
            stream=s; length=s.Length; result.Size=length;
            // Work budgets bound even a graph with repeated cross-links, independent of depth.
            operationLimit=Math.Min(500000000L,Math.Max(4096L,length/8));
            decodedLimit=length>(Int64.MaxValue-268435456L)/16 ? Int64.MaxValue : length*16+268435456L;
            itemLimit=Math.Min(2000000L,Math.Max(1L,length/8)); progress=showProgress;
        }
        public void Dispose() { if(stream!=null) stream.Dispose(); }
        void Tick() { operations++; Limit(operations<=operationLimit); }
        byte[] Read(ulong at,int count) {
            Tick(); Need(count>=0 && count<=8192 && at<=(ulong)length && (ulong)count<=(ulong)length-at);
            byte[] b=new byte[count]; stream.Position=(long)at; int done=0;
            while(done<count) { int n=stream.Read(b,done,count-done); Need(n>0); done+=n; }
            return b;
        }
        byte[] Page(ulong bid,ulong at,int type) {
            byte[] b;
            if(!pages.TryGetValue(at,out b)) {
                Need(at%512==0); b=Read(at,512);
                if(pages.Count>=256) pages.Clear(); pages.Add(at,b);
            }
            Need(b[496]==type && b[497]==type && U64(b,504)==bid && Crc(b,0,496)==U32(b,500));
            Need(b[488]<=b[489] && b[490]>0 && b[488]*b[490]<=488 && b[491]<64);
            return b;
        }
        byte[] Find(ulong key,bool nbt) {
            ulong bid=nbt ? nbtBid : bbtBid, at=nbt ? nbtOffset : bbtOffset;
            HashSet<ulong> seen=new HashSet<ulong>(); int expected=-1;
            for(int depth=0;depth<64;depth++) {
                Tick(); Need(seen.Add(at)); byte[] b=Page(bid,at,nbt ? 0x81 : 0x80);
                int count=b[488], size=b[490], level=b[491];
                Need(expected<0 || level==expected);
                Need(size==(level>0 ? 24 : (nbt ? 32 : 24)));
                int chosen=-1; ulong prev=0;
                for(int j=0;j<count;j++) {
                    // NBT keys are widened NIDs: ignore their high DWORD at every level.
                    // BBT keys are BIDs and retain all 64 bits.
                    ulong k=nbt ? U32(b,j*size) : U64(b,j*size); Need(j==0 || k>prev); prev=k;
                    if(k<=key) chosen=j;
                }
                Need(chosen>=0); int p=chosen*size;
                if(level==0) { Need((nbt ? U32(b,p) : U64(b,p))==key); return Slice(b,p,size); }
                bid=U64(b,p+8); at=U64(b,p+16); expected=level-1;
            }
            throw new InvalidDataException();
        }
        Node GetNode(uint nid) { byte[] b=Find(nid,true); return new Node { Data=U64(b,8),Sub=U64(b,16) }; }
        Block GetBlock(ulong bid) {
            bid &= ~1UL; Block b;
            if(!blocks.TryGetValue(bid,out b)) {
                byte[] e=Find(bid,false); b=new Block { Bid=bid,Offset=U64(e,8),Size=U16(e,16) };
                Need(b.Size<=8176 && b.Offset%64==0);
                if(blocks.Count>=4096) blocks.Clear(); blocks.Add(bid,b);
            }
            return b;
        }
        byte[] ReadBlock(Block block) {
            int full=(block.Size+16+63)/64*64; byte[] b=Read(block.Offset,full); int t=full-16;
            Need(U16(b,t)==block.Size && U64(b,t+8)==block.Bid && Crc(b,0,block.Size)==U32(b,t+4));
            // Charge every block materialization, including shared blocks on each read.
            Limit(block.Size<=decodedLimit-decodedBytes); decodedBytes+=block.Size;
            byte[] data=Slice(b,0,block.Size);
            return (block.Bid&2)==0 ? Decode(data,crypt,(uint)(block.Bid&0xffffffffUL)) : data;
        }
        List<Block> DataParts(ulong bid) {
            List<Block> p=new List<Block>(); HashSet<ulong> seen=new HashSet<ulong>();
            Expand(bid,0,-1,p,seen); return p;
        }
        long Expand(ulong bid,int depth,int expected,List<Block> parts,HashSet<ulong> seen) {
            Tick(); Need(depth<64 && seen.Add(bid&~1UL));
            Block block=GetBlock(bid);
            if((bid&2)==0) {
                Need(expected<=0 && parts.Count<=length/64); Limit(parts.Count<MaxBlocksPerNode);
                parts.Add(block); seen.Remove(bid&~1UL); return block.Size;
            }
            byte[] b=ReadBlock(block); Need(b.Length>=8 && b[0]==1 && (b[1]==1 || b[1]==2));
            int level=b[1], count=U16(b,2); Need(expected<0 || level==expected);
            Need(count>0 && count<=(b.Length-8)/8);
            long total=0;
            for(int j=0;j<count;j++) total+=Expand(U64(b,8+j*8),depth+1,level-1,parts,seen);
            Need(total==U32(b,4) && total<=length); seen.Remove(bid&~1UL); return total;
        }
        Node Subnode(ulong bid,uint nid) {
            HashSet<ulong> seen=new HashSet<ulong>();
            for(int depth=0;depth<64;depth++) {
                Tick(); Need(bid!=0 && (bid&2)!=0 && seen.Add(bid&~1UL));
                byte[] b=ReadBlock(GetBlock(bid)); Need(b.Length>=8 && b[0]==2 && b[1]<=1);
                int size=b[1]==0 ? 24 : 16, count=U16(b,2), chosen=-1;
                Need(count>0 && count<=(b.Length-8)/size); uint prev=0;
                for(int j=0;j<count;j++) {
                    // Both SLENTRY and SIENTRY widen a 32-bit NID; the high DWORD is unused.
                    uint k=U32(b,8+j*size); Need(j==0 || k>prev); prev=k;
                    if(k<=nid) chosen=j;
                }
                Need(chosen>=0); int p=8+chosen*size;
                if(b[1]==0) { Need(U32(b,p)==nid); return new Node { Data=U64(b,p+8),Sub=U64(b,p+16) }; }
                bid=U64(b,p+8);
            }
            throw new InvalidDataException();
        }
        void Bth(Heap heap,uint header,int key,int ent,Action<byte[],int> record) {
            byte[] b=heap.Hid(header); Need(b.Length==8 && b[0]==0xb5 && b[1]==key && b[2]==ent && b[3]<64);
            HashSet<uint> seen=new HashSet<uint>();
            BthWalk(heap,U32(b,4),b[3],key,ent,record,seen,0);
        }
        void BthWalk(Heap h,uint hid,int level,int key,int ent,Action<byte[],int> record,HashSet<uint> seen,int depth) {
            Tick(); Need(depth<64); if(hid==0) { Need(depth==0); return; }
            Need(seen.Add(hid) && seen.Count<=length/8); Limit(seen.Count<=MaxBlocksPerNode);
            byte[] b=h.Hid(hid); int size=key+(level==0 ? ent : 4); Need(b.Length>0 && b.Length%size==0);
            for(int p=0;p<b.Length;p+=size) {
                if(level==0) record(b,p); else BthWalk(h,U32(b,p+key),level-1,key,ent,record,seen,depth+1);
            }
        }
        Dictionary<ushort,Prop> Pc(Heap h) {
            Dictionary<ushort,Prop> d=new Dictionary<ushort,Prop>();
            Bth(h,h.Root,2,6,delegate(byte[] b,int p) {
                ushort id=U16(b,p); Need(!d.ContainsKey(id));
                d.Add(id,new Prop { Type=U16(b,p+2),Value=U32(b,p+4) });
            }); return d;
        }
        byte[] Property(Heap h,Dictionary<ushort,Prop> pc,ushort id) {
            Prop p; if(!pc.TryGetValue(id,out p)) return new byte[0];
            if(p.Type==2 || p.Type==3 || p.Type==11) return BitConverter.GetBytes(p.Value);
            return h.Value(p.Value);
        }
        string Text(Heap h,Dictionary<ushort,Prop> pc,ushort id) {
            try {
                Prop p; if(!pc.TryGetValue(id,out p)) return "";
                if(p.Type!=31 && p.Type!=30) return "";
                byte[] b=h.Value(p.Value);
                if(p.Type==31) { Need(b.Length%2==0); return Encoding.Unicode.GetString(b).TrimEnd('\0'); }
                Encoding encoding;
                try { encoding=Encoding.GetEncoding(1252); }
                catch(ArgumentException) { encoding=Encoding.GetEncoding(28591); }
                catch(NotSupportedException) { encoding=Encoding.GetEncoding(28591); }
                return encoding.GetString(b).TrimEnd('\0');
            } catch(ValueLimitException) {
                // Display-only senders may be discarded; global work/memory limits still stop the scan.
                if(id==0x0c1a || id==0x5d01 || id==0x0c1f) return "";
                throw;
            } catch(InvalidDataException) { return ""; }
        }
        DateTime? Time(Heap h,Dictionary<ushort,Prop> pc,ushort id) {
            try {
                Prop p; if(!pc.TryGetValue(id,out p) || p.Type!=0x40) return null;
                byte[] b=h.Value(p.Value); Need(b.Length==8);
                long ft=BitConverter.ToInt64(b,0); if(ft<=0) return null;
                try { DateTime dt=DateTime.FromFileTimeUtc(ft); return dt.Year>9000 ? (DateTime?)null : dt; }
                catch(ArgumentOutOfRangeException) { return null; }
            } catch(InvalidDataException) { return null; }
        }
        List<uint> Rows(uint nid) {
            Heap h=new Heap(this,GetNode(nid),0x7c); byte[] info=h.Hid(h.Root);
            Need(info.Length>=22 && info[0]==0x7c && info.Length==22+8*info[1]);
            int rowSize=U16(info,8), bitmap=U16(info,6);
            Need(rowSize>=4 && rowSize<=8176 && bitmap<=rowSize && U16(info,2)<=U16(info,4) && U16(info,4)<=bitmap);
            int idOffset=-1, idBit=-1;
            for(int p=22;p<info.Length;p+=8) {
                int off=U16(info,p+4), size=info[p+6], bit=info[p+7];
                Need(off<=bitmap-size && bit/8<rowSize-bitmap);
                if(U32(info,p)==0x67f20003) { Need(size==4); idOffset=off; idBit=bit; }
            }
            Need(idOffset>=0);
            List<Row> rows=new List<Row>(); HashSet<uint> indexes=new HashSet<uint>();
            Bth(h,U32(info,10),4,4,delegate(byte[] b,int p) {
                Limit(rows.Count<itemLimit); uint index=U32(b,p+4); Need(indexes.Add(index));
                rows.Add(new Row { Id=U32(b,p),Index=index });
            });
            rows.Sort(delegate(Row a,Row b) { return a.Index.CompareTo(b.Index); });
            uint hnid=U32(info,14); List<uint> ids=new List<uint>();
            if(rows.Count==0) return ids;
            List<Block> parts=null; byte[] matrix=null; int cached=-1;
            if((hnid&31)==0) matrix=h.Hid(hnid); else parts=DataParts(Subnode(h.N.Sub,hnid).Data);
            foreach(Row row in rows) {
                Tick(); int pos;
                if(parts==null) { Need((ulong)row.Index*(ulong)rowSize<=(ulong)matrix.Length); pos=checked((int)((long)row.Index*rowSize)); }
                else {
                    int per=8176/rowSize; uint bi=row.Index/(uint)per; Need(bi<(uint)parts.Count);
                    if(cached!=(int)bi) { matrix=ReadBlock(parts[(int)bi]); cached=(int)bi; }
                    pos=(int)(row.Index%(uint)per)*rowSize;
                }
                Need(pos<=matrix.Length-rowSize && (matrix[pos+bitmap+idBit/8]&(1<<(7-idBit%8)))!=0);
                Need(U32(matrix,pos+idOffset)==row.Id); ids.Add(row.Id);
            }
            return ids;
        }
        static void Count(SortedDictionary<string,long> d,string k) { long n; d.TryGetValue(k,out n); d[k]=n+1; }
        public static bool IsMail(string cls) {
            if(String.IsNullOrEmpty(cls)) return true;
            foreach(string p in new string[] { "IPM.Note","IPM.Schedule.Meeting","IPM.Post","REPORT." })
                if(cls.StartsWith(p,StringComparison.OrdinalIgnoreCase)) return true;
            return false;
        }
        void Damage(Folder f) {
            result.Damaged=true;
            if(f!=null) { f.Unreadable++; result.Unreadable++; }
            else DamageStructure("the PST folder tree or B-trees could not be read");
        }
        void DamageStructure(string reason) {
            result.Damaged=true;
            if(result.DamageReasons.Contains(reason)) return;
            Retain(reason.Length);
            result.DamageReasons.Add(reason);
        }
        void Retain(long count) {
            Limit(count>=0 && retainedCharacters<=retainedLimit-count);
            retainedCharacters+=count;
        }
        void Item(uint nid,Folder f) {
            try {
                Limit(++scanned<=itemLimit); Need(messages.Add(nid));
                Heap h=new Heap(this,GetNode(nid),0xbc); Dictionary<ushort,Prop> pc=Pc(h);
                string cls=Text(h,pc,0x001a); if(cls.Length==0) cls="IPM.Note";
                DateTime? time=Time(h,pc,0x0e06); if(!time.HasValue) time=Time(h,pc,0x0039);
                // Read all required properties before committing any of this item's counts.
                Mail m=new Mail { Id=Text(h,pc,0x1035),Subject=Text(h,pc,0x0037),Time=time,Folder=f.Path };
                if(m.Subject.Length>0 && m.Subject[0]=='\u0001') m.Subject=m.Subject.Substring(Math.Min(2,m.Subject.Length));
                m.IsMail=IsMail(cls);
                string name=Text(h,pc,0x0c1a), email=Text(h,pc,0x5d01);
                if(email.Length==0) email=Text(h,pc,0x0c1f);
                m.From=name.Length>0 && email.Length>0 ? name+" <"+email+">" : name+email;
                if(!f.Classes.ContainsKey(cls)) Retain(cls.Length);
                Retain((long)m.Id.Length+m.Subject.Length+m.From.Length);
                result.Mail.Add(m);
                f.Items++; result.Items++; Count(f.Classes,cls);
                Count(f.Years,time.HasValue ? time.Value.ToLocalTime().Year.ToString("D4",CultureInfo.InvariantCulture) : "unknown");
                if(IsMail(cls)) {
                    f.MailItems++; result.MailItems++;
                    if(time.HasValue) {
                        if(!result.Oldest.HasValue || time.Value<result.Oldest.Value) result.Oldest=time;
                        if(!result.Newest.HasValue || time.Value>result.Newest.Value) result.Newest=time;
                    }
                }
            } catch(LimitException) { throw; } catch(OutOfMemoryException) { throw; } catch { Damage(f); }
            if(progress && (DateTime.UtcNow-lastProgress).TotalSeconds>=1) {
                Console.Error.WriteLine("Scanned "+scanned.ToString(CultureInfo.InvariantCulture)+" items..."); lastProgress=DateTime.UtcNow;
            }
        }
        void WalkFolder(uint nid,string parent,int depth,bool top) {
            if((nid&31)==3) return;
            try {
                Need(depth<64 && folders.Add(nid)); Limit(folders.Count<=itemLimit && folders.Count<=100000);
                Heap h=new Heap(this,GetNode(nid),0xbc); Dictionary<ushort,Prop> pc=Pc(h);
                string name=Text(h,pc,0x3001), path=top ? "(top)" : (parent.Length==0 ? name : parent+"/"+name);
                Limit(path.Length<=16384); Retain(path.Length);
                Folder f=new Folder { Path=path }; List<uint> contents=null;
                try { contents=Rows((nid&~31U)|14U); }
                catch(LimitException) { throw; } catch(OutOfMemoryException) { throw; }
                catch { DamageStructure("the contents of folder "+path+" could not be read"); }
                bool listed=!top || contents==null || contents.Count>0;
                if(listed) result.Folders.Add(f);
                if(contents!=null) foreach(uint id in contents) Item(id,f);
                List<uint> children;
                try { children=Rows((nid&~31U)|13U); }
                catch(LimitException) { throw; } catch(OutOfMemoryException) { throw; }
                catch {
                    if(!listed) result.Folders.Add(f);
                    DamageStructure("the hierarchy of folder "+path+" could not be read"); return;
                }
                foreach(uint child in children) WalkFolder(child,top ? "" : path,depth+1,false);
            } catch(LimitException) { throw; } catch(OutOfMemoryException) { throw; }
            catch { DamageStructure(top ? "the top folder could not be read" : "a folder under "+(parent.Length==0 ? "the top folder" : parent)+" could not be read"); }
        }
        Inventory Scan() {
            try {
                byte[] h=Read(0,(int)Math.Min(length,564)); string status=HeaderStatus(h);
                if(status=="NOT_A_PST" || status=="PST_UNSUPPORTED") {
                    result.Error=status;
                    if(status=="NOT_A_PST") return result;
                    int ver=U16(h,10);
                    if(ver==36 || ver==37) result.UnsupportedReason="OST format is not supported.";
                    else if(ver==14 || ver==15) result.UnsupportedReason="ANSI PST from Outlook 2002 or older is not supported.";
                    else if(h[0x201]==0x10) result.UnsupportedReason="Windows Information Protection protected PST is not supported.";
                    else result.UnsupportedReason="unknown encryption method 0x"+h[0x201].ToString("X2",CultureInfo.InvariantCulture);
                    return result;
                }
                if(status.Length>0) DamageStructure("the PST header could not be validated");
                Need(h.Length>=564); crypt=h[0x201]; Need(crypt<=2);
                result.Encryption=new string[] { "none","permute","cyclic" }[crypt];
                if(U64(h,0xb8)>(ulong)length) DamageStructure("the PST header's declared file length is invalid");
                nbtBid=U64(h,0xd8); nbtOffset=U64(h,0xe0); bbtBid=U64(h,0xe8); bbtOffset=U64(h,0xf0);
                Heap store=new Heap(this,GetNode(0x21),0xbc); Dictionary<ushort,Prop> pc=Pc(store);
                result.DisplayName=Text(store,pc,0x3001); byte[] entry=Property(store,pc,0x35e0);
                Need(entry.Length==24); uint ipm=U32(entry,20); Need((ipm&31)==2);
                WalkFolder(ipm,"",0,true);
            } catch(LimitException) { result.Limited=true; }
            catch(OutOfMemoryException) { result.Limited=true; }
            catch {
                try { Damage(null); }
                catch(LimitException) { result.Limited=true; }
                catch(OutOfMemoryException) { result.Limited=true; }
            }
            return result;
        }
        public static Inventory ScanBytes(byte[] b) { using(Reader r=new Reader(new MemoryStream(b,false),false)) return r.Scan(); }
        public static string OpenError(Exception e) {
            return (e.HResult&65535)==32 ? "PST_LOCKED" : "PST_NO_ACCESS";
        }
        public static Inventory ScanFile(string path) {
            Stream s;
            try { s=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.Read,65536,FileOptions.RandomAccess); }
            catch(Exception e) { return new Inventory { Error=OpenError(e) }; }
            bool show=false; try { show=!Console.IsErrorRedirected; } catch { }
            using(Reader r=new Reader(s,show)) {
                r.result.LastWriteUtc=File.GetLastWriteTimeUtc(path);
                return r.Scan();
            }
        }
    }
}
'@
    Add-Type -TypeDefinition $source -Language CSharp -ErrorAction Stop | Out-Null
}

function Stop-PstCc {
    param([int]$Code, [string]$Message)
    $script:PstCcFailureCode = $Code
    $script:PstCcFailureMessage = $Message
    throw 'PSTCC_STOP'
}

function Get-PstCcProperty {
    param($Object, [string]$Name, $Default = $null)
    if ($null -eq $Object) { return $Default }
    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Contains($Name)) { return $Object[$Name] }
        return $Default
    }
    $p = $Object.PSObject.Properties[$Name]
    if ($null -ne $p) { return $p.Value }
    return $Default
}

function Resolve-PstCcPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { Stop-PstCc 3 'a file path is required' }
    if ($Path -eq '~') { $Path = $HOME }
    elseif ($Path.StartsWith('~\') -or $Path.StartsWith('~/')) {
        $Path = Join-Path $HOME $Path.Substring(2)
    }
    # The FileSystem provider resolves a single leading slash against the current drive.
    try { return $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path) }
    catch { Stop-PstCc 3 'invalid file path' }
}

function Read-PstCcArguments {
    param([object[]]$Arguments)
    if ($null -eq $Arguments) { $Arguments = @() }
    $o = @{ Pst = ''; Json = $false; Mailbox = $false; Tenant = 'common'; MissingCsv = ''; GraphBase = '' }
    $seen = @{}
    for ($i = 0; $i -lt $Arguments.Count; $i++) {
        $key = ([string]$Arguments[$i]).ToLowerInvariant()
        if ($key -notin @('-pst', '-json', '-mailbox', '-tenant', '-missingcsv') -or $seen.ContainsKey($key)) {
            Stop-PstCc 3 'unknown or duplicate option'
        }
        $seen[$key] = $true
        if ($key -eq '-json') { $o.Json = $true; continue }
        if ($key -eq '-mailbox') { $o.Mailbox = $true; continue }
        $i++
        if ($i -ge $Arguments.Count -or ([string]$Arguments[$i]).StartsWith('-') -or
            [string]::IsNullOrWhiteSpace([string]$Arguments[$i])) { Stop-PstCc 3 'an option requires a value' }
        switch ($key) {
            '-pst' { $o.Pst = [string]$Arguments[$i] }
            '-tenant' { $o.Tenant = [string]$Arguments[$i] }
            '-missingcsv' { $o.MissingCsv = [string]$Arguments[$i] }
        }
    }
    if (-not $seen.ContainsKey('-pst')) { Stop-PstCc 3 '-Pst is required' }
    if (-not $o.Mailbox -and ($seen.ContainsKey('-tenant') -or $seen.ContainsKey('-missingcsv'))) {
        Stop-PstCc 3 '-Tenant and -MissingCsv require -Mailbox'
    }
    if ($o.Tenant -notmatch '^[A-Za-z0-9][A-Za-z0-9.-]{0,252}$') { Stop-PstCc 3 'invalid tenant' }
    $o.Pst = Resolve-PstCcPath $o.Pst
    if (-not [IO.File]::Exists($o.Pst)) { Stop-PstCc 3 'PST file does not exist' }
    if ($o.MissingCsv) {
        $o.MissingCsv = Resolve-PstCcPath $o.MissingCsv
        if ([IO.File]::Exists($o.MissingCsv) -or [IO.Directory]::Exists($o.MissingCsv) -or
            [IO.File]::Exists($o.MissingCsv + '.partial') -or [IO.Directory]::Exists($o.MissingCsv + '.partial')) {
            Stop-PstCc 3 'CSV destination or partial file already exists'
        }
        if (-not [IO.Directory]::Exists([IO.Path]::GetDirectoryName($o.MissingCsv))) {
            Stop-PstCc 3 'CSV destination folder does not exist'
        }
    }
    if (-not [string]::IsNullOrEmpty($env:PSTCC_GRAPH_BASE)) {
        $u = $null
        if (-not [Uri]::TryCreate($env:PSTCC_GRAPH_BASE, [UriKind]::Absolute, [ref]$u) -or
            $u.Host -cne '127.0.0.1' -or $u.Scheme -notin @('http', 'https') -or
            $u.UserInfo -or $u.Query -or $u.Fragment) { Stop-PstCc 3 'invalid Graph test host' }
        $o.GraphBase = $u.AbsoluteUri.TrimEnd('/')
    }
    return $o
}

function ConvertTo-PstCcLocalDate {
    param($Time)
    if ($null -eq $Time) { return $null }
    return ([datetime]$Time).ToLocalTime().ToString('yyyy-MM-ddTHH:mm:sszzz', [Globalization.CultureInfo]::InvariantCulture)
}

function ConvertFrom-PstCcGraphDate {
    param($Value)
    if ($Value -is [datetime]) { return $Value.ToUniversalTime() }
    if ($Value -is [datetimeoffset]) { return $Value.UtcDateTime }
    if ([string]::IsNullOrEmpty([string]$Value)) { return $null }
    $dt = [datetimeoffset]::MinValue
    if (-not [datetimeoffset]::TryParse([string]$Value, [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$dt)) { Stop-PstCc 4 'cannot reach Microsoft' }
    return $dt.UtcDateTime
}

function ConvertTo-PstCcYearMap {
    param($Map)
    $ordered = [ordered]@{}
    foreach ($k in @($Map.Keys | Where-Object { $_ -ne 'unknown' } | Sort-Object)) { $ordered[[string]$k] = $Map[$k] }
    if ($Map.ContainsKey('unknown')) { $ordered['unknown'] = $Map['unknown'] }
    return ,$ordered
}

function ConvertTo-PstCcInventory {
    param($Inventory, [string]$Path)
    $size = $Inventory.Size
    if ($size -eq 0) { try { $size = (New-Object IO.FileInfo($Path)).Length } catch { $size = 0 } }
    $p = [ordered]@{ path = $Path; size_bytes = $size }
    if ($Inventory.Error) { return $p }
    $p.format = 'unicode'; $p.encryption = $Inventory.Encryption; $p.display_name = $Inventory.DisplayName
    $p.items = $Inventory.Items; $p.mail_items = $Inventory.MailItems; $p.unreadable_items = $Inventory.Unreadable
    $p.oldest_mail = ConvertTo-PstCcLocalDate $Inventory.Oldest
    $p.newest_mail = ConvertTo-PstCcLocalDate $Inventory.Newest
    $p.folders = @(
        foreach ($f in $Inventory.Folders) {
            [ordered]@{ path = $f.Path; items = $f.Items; mail_items = $f.MailItems; unreadable = $f.Unreadable
                by_year = (ConvertTo-PstCcYearMap $f.Years); classes = $f.Classes }
        }
    )
    return $p
}

function New-PstCcHttpRequest {
    param([string]$Method, [string]$Url, $Headers)
    # Disable redirects: bearer credentials and device/refresh codes never cross hosts.
    $request = [Net.HttpWebRequest]::Create($Url)
    $request.Method = $Method; $request.AllowAutoRedirect = $false
    $request.Timeout = 100000; $request.ReadWriteTimeout = 100000
    $request.Proxy = [Net.WebRequest]::GetSystemWebProxy()
    if ($null -ne $request.Proxy) { $request.Proxy.Credentials = [Net.CredentialCache]::DefaultCredentials }
    $request.Accept = 'application/json'
    foreach ($key in $Headers.Keys) { $request.Headers[[string]$key] = [string]$Headers[$key] }
    return $request
}

function Invoke-PstCcHttp {
    param([string]$Method, [string]$Url, [string]$Body, $Headers, [bool]$OAuth)
    $request = New-PstCcHttpRequest $Method $Url $Headers
    $deadline = New-Object PstCc010.RequestDeadline($request, 100000)
    try {
        $response = $null
        try {
            if ($Method -eq 'POST') {
                $bytes = [Text.Encoding]::UTF8.GetBytes($Body)
                $request.ContentType = 'application/x-www-form-urlencoded'
                $request.ContentLength = $bytes.Length
                $s = $request.GetRequestStream()
                try { $s.Write($bytes, 0, $bytes.Length) } finally { $s.Dispose() }
            }
            $response = $request.GetResponse()
        } catch [Net.WebException] {
            $response = $_.Exception.Response
            if ($null -eq $response) { return @{ Status = 0; Headers = @{}; Body = $null } }
        } catch { return @{ Status = 0; Headers = @{}; Body = $null } }
        try {
            $status = [int]$response.StatusCode
            $rh = @{ 'Retry-After' = $response.Headers['Retry-After'] }
            $data = $null
            if (($status -ge 200 -and $status -lt 300) -or $OAuth) {
                if ($response.ContentLength -gt 16777216) { return @{ Status = 0; Headers = @{}; Body = $null } }
                $reader = New-Object IO.StreamReader($response.GetResponseStream(), [Text.Encoding]::UTF8)
                try {
                    $builder = New-Object Text.StringBuilder
                    $buf = New-Object char[] 8192
                    while (($n = $reader.Read($buf, 0, $buf.Length)) -gt 0) {
                        if ($builder.Length + $n -gt 16777216) { return @{ Status = 0; Headers = @{}; Body = $null } }
                        [void]$builder.Append($buf, 0, $n)
                    }
                    $data = [PstCc010.JsonReader]::Parse($builder.ToString())
                } catch { return @{ Status = 0; Headers = @{}; Body = $null } }
                finally { $reader.Dispose() }
            }
            return @{ Status = $status; Headers = $rh; Body = $data }
        } finally { if ($null -ne $response) { $response.Dispose() } }
    } finally { $deadline.Dispose() }
}

function New-PstCcGraphContext {
    param($Options, [scriptblock]$Transport = ${function:Invoke-PstCcHttp},
        [scriptblock]$Sleep = { param($Seconds) Start-Sleep -Seconds $Seconds })
    $base = 'https://graph.microsoft.com'; $login = 'https://login.microsoftonline.com'
    $token = ''
    if ($Options.GraphBase) { $base = $Options.GraphBase; $login = $Options.GraphBase; $token = [string]$env:PSTCC_TEST_TOKEN }
    return @{ Base = $base; Login = $login; Tenant = $Options.Tenant; Access = $token; Refresh = ''
        Scope = 'https://graph.microsoft.com/Mail.ReadBasic https://graph.microsoft.com/User.Read offline_access'
        Transport = $Transport; Sleep = $Sleep; TestHook = [bool]$Options.GraphBase }
}

function ConvertTo-PstCcForm {
    param($Fields)
    return (@(foreach ($k in $Fields.Keys) {
        [Uri]::EscapeDataString([string]$k) + '=' + [Uri]::EscapeDataString([string]$Fields[$k])
    }) -join '&')
}

function Invoke-PstCcRetryRequest {
    param($Context, [string]$Method, [string]$Url, [string]$Body, $Headers, [bool]$OAuth, [switch]$Optional)
    $throttles = 0; $servers = 0
    while ($true) {
        try { $r = & $Context.Transport $Method $Url $Body $Headers $OAuth }
        catch { $r = @{ Status = 0; Headers = @{}; Body = $null } }
        $status = [int]$r.Status
        if (($status -ge 200 -and $status -lt 300) -or $Optional) { return $r }
        if ($status -in @(429, 503) -and $throttles -lt 8) {
            $throttles++
            $delay = 10; $seconds = 0
            $raw = Get-PstCcProperty (Get-PstCcProperty $r 'Headers' @{}) 'Retry-After' ''
            if ([int]::TryParse([string]$raw, [ref]$seconds)) { $delay = [Math]::Max(0, [Math]::Min(120, $seconds)) }
            & $Context.Sleep $delay
            continue
        }
        if (($status -eq 0 -or ($status -ge 500 -and $status -le 599 -and $status -ne 503)) -and $servers -lt 3) {
            & $Context.Sleep ([int][Math]::Pow(2, $servers + 1)); $servers++
            continue
        }
        # OAuth 400 responses (pending, slow_down, declined, expired) go straight to the caller.
        return $r
    }
}

function Request-PstCcOAuth {
    param($Context, [string]$Endpoint, $Fields)
    $url = $Context.Login + '/' + $Context.Tenant + '/oauth2/v2.0/' + $Endpoint
    return Invoke-PstCcRetryRequest $Context 'POST' $url (ConvertTo-PstCcForm $Fields) @{} $true
}

function Set-PstCcTokens {
    param($Context, $Body)
    $access = [string](Get-PstCcProperty $Body 'access_token' '')
    if ([string]::IsNullOrEmpty($access)) { Stop-PstCc 4 'cannot reach Microsoft' }
    $Context.Access = $access
    $refresh = [string](Get-PstCcProperty $Body 'refresh_token' '')
    if ($refresh) { $Context.Refresh = $refresh }
}

function Connect-PstCcGraph {
    param($Context)
    if ($Context.TestHook) { return }
    $client = '14d82eec-204b-4c2f-b7e8-296a70dab67e'
    $r = Request-PstCcOAuth $Context 'devicecode' @{ client_id = $client; scope = $Context.Scope }
    if ($r.Status -ne 200) { Stop-PstCc 4 'cannot reach Microsoft' }
    $device = [string](Get-PstCcProperty $r.Body 'device_code' '')
    $message = [string](Get-PstCcProperty $r.Body 'message' '')
    if (-not $device -or -not $message) { Stop-PstCc 4 'cannot reach Microsoft' }
    [Console]::Error.WriteLine(($message -replace '[\x00-\x08\x0B\x0C\x0E-\x1F]', ' '))
    $interval = 5
    $v = 0
    if ([int]::TryParse([string](Get-PstCcProperty $r.Body 'interval' 5), [ref]$v)) { $interval = [Math]::Max(1, [Math]::Min(900, $v)) }
    $expires = 900
    if ([int]::TryParse([string](Get-PstCcProperty $r.Body 'expires_in' 900), [ref]$v)) { $expires = [Math]::Max(1, [Math]::Min(900, $v)) }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while ($watch.Elapsed.TotalSeconds -lt $expires) {
        $remaining = [Math]::Max(1, [int][Math]::Ceiling($expires - $watch.Elapsed.TotalSeconds))
        & $Context.Sleep ([Math]::Min($interval, $remaining))
        if ($watch.Elapsed.TotalSeconds -ge $expires) { break }
        $r = Request-PstCcOAuth $Context 'token' @{ client_id = $client; device_code = $device; grant_type = 'urn:ietf:params:oauth:grant-type:device_code' }
        if ($r.Status -eq 200) { Set-PstCcTokens $Context $r.Body; return }
        $err = [string](Get-PstCcProperty $r.Body 'error' '')
        switch ($err) {
            'authorization_pending' { continue }
            'slow_down' { $interval = [Math]::Min(900, $interval + 5); continue }
            'authorization_declined' { Stop-PstCc 4 'sign-in was declined' }
            'access_denied' { Stop-PstCc 4 'sign-in was declined' }
            'expired_token' { Stop-PstCc 4 'sign-in code expired' }
            default { Stop-PstCc 4 'cannot reach Microsoft' }
        }
    }
    Stop-PstCc 4 'sign-in code expired'
}

function Assert-PstCcGraphUrl {
    param($Context, [string]$Url)
    $u = $null; $b = [Uri]$Context.Base
    if (-not [Uri]::TryCreate($Url, [UriKind]::Absolute, [ref]$u) -or
        $u.Scheme -cne $b.Scheme -or $u.Host -cne $b.Host -or $u.Port -ne $b.Port -or $u.UserInfo -or $u.Fragment) {
        Stop-PstCc 4 'Microsoft Graph returned an unexpected link'
    }
    # Graph owns nextLink path/query syntax. URLs we construct use fixed paths and fields.
}

function Invoke-PstCcGraphRequest {
    param($Context, [string]$Url, [switch]$Optional)
    Assert-PstCcGraphUrl $Context $Url
    $refreshed = $false
    while ($true) {
        $r = Invoke-PstCcRetryRequest $Context 'GET' $Url '' @{ Authorization = ('Bearer ' + $Context.Access) } $false -Optional:$Optional
        $status = [int]$r.Status
        if ($status -ge 200 -and $status -lt 300) { return $r.Body }
        if ($Optional) { return $null }
        if ($status -eq 401 -and -not $refreshed -and $Context.Refresh -and -not $Context.TestHook) {
            $refreshed = $true
            $t = Request-PstCcOAuth $Context 'token' @{ client_id = '14d82eec-204b-4c2f-b7e8-296a70dab67e'; grant_type = 'refresh_token'; refresh_token = $Context.Refresh; scope = $Context.Scope }
            if ($t.Status -ne 200) { Stop-PstCc 4 'Microsoft Graph refused the request (HTTP 401)' }
            Set-PstCcTokens $Context $t.Body
            continue
        }
        if ($status -ge 100 -and $status -le 599) { Stop-PstCc 4 ('Microsoft Graph refused the request (HTTP ' + $status + ')') }
        Stop-PstCc 4 'cannot reach Microsoft'
    }
}

function Get-PstCcGraphPages {
    param($Context, [string]$Url)
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    $count = 0
    while ($Url) {
        if (-not $seen.Add($Url) -or $seen.Count -gt 100000) { Stop-PstCc 4 'cannot reach Microsoft' }
        $page = Invoke-PstCcGraphRequest $Context $Url
        foreach ($value in @(Get-PstCcProperty $page 'value' @())) {
            if ($null -eq $value) { continue }
            $count++
            if ($count -gt 2000000) { Stop-PstCc 4 'cannot reach Microsoft' }
            Write-Output $value
        }
        $Url = [string](Get-PstCcProperty $page '@odata.nextLink' '')
    }
}

function Read-PstCcGraphFolders {
    param($Context, $State, [string]$Url, [string]$Parent = '', [int]$Depth = 0)
    if ($Depth -ge 64) { Stop-PstCc 4 'cannot reach Microsoft' }
    Get-PstCcGraphPages $Context $Url | ForEach-Object {
        $f = $_
        $id = [string](Get-PstCcProperty $f 'id' '')
        if (-not $id -or -not $State.Seen.Add($id) -or $State.Seen.Count -gt 100000) { Stop-PstCc 4 'cannot reach Microsoft' }
        $name = [string](Get-PstCcProperty $f 'displayName' '')
        $path = $name
        if ($Parent) { $path = $Parent + '/' + $name }
        $entry = [ordered]@{ path = $path; messages = 0L; missing = 0L; by_year_missing = @{} }
        [void]$State.Folders.Add($entry)
        $endpoint = $Context.Base + '/v1.0/me/mailFolders/' + [Uri]::EscapeDataString($id)
        $folderIndex = $State.Folders.Count - 1
        Get-PstCcGraphPages $Context ($endpoint + '/messages?$select=internetMessageId,receivedDateTime,sentDateTime,subject,from&$top=500') | ForEach-Object {
            $g = $_
            if ($State.Mail.Count -ge 2000000) { Stop-PstCc 4 'cannot reach Microsoft' }
            $m = New-Object PstCc010.Mail
            $m.Id = [PstCc010.Matching]::NormalizeId([string](Get-PstCcProperty $g 'internetMessageId' ''))
            $m.Subject = [string](Get-PstCcProperty $g 'subject' '')
            $m.Folder = $path
            $m.FolderIndex = $folderIndex
            $time = ConvertFrom-PstCcGraphDate (Get-PstCcProperty $g 'receivedDateTime')
            if ($null -eq $time) { $time = ConvertFrom-PstCcGraphDate (Get-PstCcProperty $g 'sentDateTime') }
            $m.Time = $time
            $address = Get-PstCcProperty (Get-PstCcProperty $g 'from') 'emailAddress'
            $senderName = [string](Get-PstCcProperty $address 'name' '')
            $email = [string](Get-PstCcProperty $address 'address' '')
            if ($senderName -and $email) { $m.From = $senderName + ' <' + $email + '>' } else { $m.From = $senderName + $email }
            [void]$State.Mail.Add($m)
            $entry.messages++
        }
        if ([long](Get-PstCcProperty $f 'totalItemCount' $entry.messages) -ne $entry.messages) { [void]$State.Changed.Add($path) }
        Read-PstCcGraphFolders $Context $State ($endpoint + '/childFolders?includeHiddenFolders=true&$top=100') $path ($Depth + 1)
    }
}

function Read-PstCcMailbox {
    param($Context)
    Connect-PstCcGraph $Context
    $snapshot = [datetime]::UtcNow.ToString('o', [Globalization.CultureInfo]::InvariantCulture)
    $me = Invoke-PstCcGraphRequest $Context ($Context.Base + '/v1.0/me') -Optional
    $account = Get-PstCcProperty $me 'userPrincipalName'
    if (-not $account) { $account = Get-PstCcProperty $me 'mail' }
    if (-not $account) { $account = $null }
    $state = @{ Account = $account; Snapshot = $snapshot
        Mail = (New-Object 'System.Collections.Generic.List[PstCc010.Mail]')
        Folders = (New-Object 'System.Collections.Generic.List[object]')
        Changed = (New-Object 'System.Collections.Generic.List[string]')
        Seen = (New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)) }
    Read-PstCcGraphFolders $Context $state ($Context.Base + '/v1.0/me/mailFolders?includeHiddenFolders=true&$top=100')
    return $state
}

function ConvertTo-PstCcMailbox {
    param($State, $Comparison)
    foreach ($m in $Comparison.MissingList) {
        $f = $State.Folders[$m.FolderIndex]; $f.missing++
        $year = 'unknown'
        if ($null -ne $m.Time) { $year = $m.Time.ToLocalTime().Year.ToString('D4', [Globalization.CultureInfo]::InvariantCulture) }
        if (-not $f.by_year_missing.ContainsKey($year)) { $f.by_year_missing[$year] = 0L }
        $f.by_year_missing[$year]++
    }
    foreach ($f in $State.Folders) { $f.by_year_missing = ConvertTo-PstCcYearMap $f.by_year_missing }
    $sample = @(foreach ($m in @($Comparison.MissingList | Select-Object -First 50)) {
        [ordered]@{ folder = $m.Folder; date = (ConvertTo-PstCcLocalDate $m.Time); from = $m.From; subject = $m.Subject }
    })
    return [ordered]@{ account = $State.Account; snapshot_utc = $State.Snapshot; messages = $State.Mail.Count
        in_pst = $Comparison.InPst; missing = $Comparison.Missing; after_export = $Comparison.AfterExport
        only_in_pst = $Comparison.OnlyInPst; folders = @($State.Folders.ToArray()); missing_sample = $sample }
}

function ConvertTo-PstCcCsvCell {
    param($Value)
    $s = [string]$Value
    if ($s -match '^[=+@\-\t\r]') { $s = "'" + $s }
    return '"' + $s.Replace('"', '""') + '"'
}

function Write-PstCcCsv {
    param([string]$Path, $Missing)
    $partial = $Path + '.partial'; $created = $false; $writer = $null; $file = $null
    try {
        if ([IO.File]::Exists($Path) -or [IO.Directory]::Exists($Path)) { Stop-PstCc 3 'CSV destination already exists' }
        $file = New-Object IO.FileStream($partial, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        $created = $true
        $writer = New-Object IO.StreamWriter($file, (New-Object Text.UTF8Encoding($true)))
        $writer.WriteLine('Folder,Received,From,Subject')
        foreach ($m in $Missing) {
            $cells = @($m.Folder, (ConvertTo-PstCcLocalDate $m.Time), $m.From, $m.Subject)
            $writer.WriteLine((@($cells | ForEach-Object { ConvertTo-PstCcCsvCell $_ }) -join ','))
        }
        $writer.Flush(); $file.Flush($true); $writer.Dispose(); $writer = $null; $file = $null
        [IO.File]::Move($partial, $Path)
    } catch { Stop-PstCc 3 'cannot create CSV file; choose a new writable path' }
    finally {
        if ($null -ne $writer) { $writer.Dispose() }
        if ($null -ne $file) { $file.Dispose() }
        if ($created -and [IO.File]::Exists($partial)) { [IO.File]::Delete($partial) }
    }
}

function New-PstCcFinding {
    param([string]$Code, [string]$Severity, [string]$Message)
    return [ordered]@{ code = $Code; severity = $Severity; message = $Message }
}

function Get-PstCcFindings {
    param($Inventory, $State, $Comparison)
    # Emit directly in the contract's order, including repeat MAILBOX_CHANGED entries.
    switch ($Inventory.Error) {
        'NOT_A_PST' { New-PstCcFinding 'NOT_A_PST' 'error' 'This is not an Outlook data file.'; return }
        'PST_UNSUPPORTED' { New-PstCcFinding 'PST_UNSUPPORTED' 'error' $Inventory.UnsupportedReason; return }
        'PST_LOCKED' { New-PstCcFinding 'PST_LOCKED' 'error' "Outlook has this file open. Close Outlook, or remove the file from Outlook's folder list, and run again."; return }
        'PST_NO_ACCESS' { New-PstCcFinding 'PST_NO_ACCESS' 'error' "You don't have permission to read this file."; return }
    }
    if ($Inventory.Limited) { New-PstCcFinding 'PST_LIMIT' 'error' 'A work or memory limit stopped the scan; counts are incomplete.' }
    if ($Inventory.Damaged) {
        $damage = $Inventory.DamageReason
        if ($Inventory.Unreadable -gt 0) {
            $noun = ' unreadable items'
            if ($Inventory.Unreadable -eq 1) { $noun = ' unreadable item' }
            $items = (Format-PstCcNumber $Inventory.Unreadable) + $noun
            if ($damage) { $damage = $items + '; ' + $damage } else { $damage = $items }
        }
        if (-not $damage) { $damage = 'the PST file structures could not be read' }
        New-PstCcFinding 'PST_DAMAGED' 'error' ($damage + '. Run scanpst (Inbox Repair Tool) on a copy.')
    }
    if ($null -ne $Comparison -and $Comparison.Missing -gt 0) {
        $dates = @($Comparison.MissingList | Where-Object { $null -ne $_.Time } | Sort-Object Time)
        $old = 'unknown'; $new = 'unknown'
        if ($dates.Count -gt 0) { $old = ConvertTo-PstCcLocalDate $dates[0].Time; $new = ConvertTo-PstCcLocalDate $dates[-1].Time }
        New-PstCcFinding 'MISSING_MAIL' 'error' ((Format-PstCcNumber $Comparison.Missing) + ' missing messages, from ' + $old + ' to ' + $new + '.')
    }
    if ($null -ne $Comparison -and $Comparison.Cached) {
        New-PstCcFinding 'CACHED_EXPORT_LIKELY' 'warning' 'cached export: Outlook Account Settings: set "Download email for the past" to All, wait for sync, export again.'
    }
    if ($null -ne $State) { foreach ($path in $State.Changed) { New-PstCcFinding 'MAILBOX_CHANGED' 'warning' ('Mailbox changed while listing folder: ' + $path) } }
    if ($Inventory.MailItems -eq 0) { New-PstCcFinding 'NO_MAIL' 'warning' 'The PST contains no mail items.' }
    $old = 'unknown'; $new = 'unknown'
    if ($null -ne $Inventory.Oldest) { $old = ConvertTo-PstCcLocalDate $Inventory.Oldest }
    if ($null -ne $Inventory.Newest) { $new = ConvertTo-PstCcLocalDate $Inventory.Newest }
    New-PstCcFinding 'PST_SUMMARY' 'info' ((Format-PstCcNumber $Inventory.Items) + ' items, ' + (Format-PstCcNumber $Inventory.Folders.Count) + ' folders; mail from ' + $old + ' to ' + $new + '.')
    if ($null -ne $Comparison) {
        if ($Comparison.Missing -eq 0) { New-PstCcFinding 'COMPLETE' 'info' 'The PST contains every message from the mailbox snapshot, excluding arrivals after export.' }
        if ($Comparison.AfterExport -gt 0) { New-PstCcFinding 'AFTER_EXPORT' 'info' ((Format-PstCcNumber $Comparison.AfterExport) + ' messages arrived after export.') }
        if ($Comparison.OnlyInPst -gt 0) { New-PstCcFinding 'ONLY_IN_PST' 'info' ((Format-PstCcNumber $Comparison.OnlyInPst) + ' messages are only in the PST.') }
    }
}

function Get-PstCcVerdict {
    param([object[]]$Findings)
    $codes = @($Findings | ForEach-Object { $_.code })
    foreach ($c in @('NOT_A_PST', 'PST_UNSUPPORTED', 'PST_LOCKED', 'PST_NO_ACCESS', 'PST_LIMIT', 'PST_DAMAGED')) {
        if ($c -in $codes) { return @{ Verdict = 'action'; Exit = 2 } }
    }
    if ('MISSING_MAIL' -in $codes) { return @{ Verdict = 'missing'; Exit = 1 } }
    if (@($Findings | Where-Object { $_.severity -eq 'warning' }).Count -gt 0) { return @{ Verdict = 'check'; Exit = 1 } }
    return @{ Verdict = 'ok'; Exit = 0 }
}

function Format-PstCcText {
    param($Value, [int]$Width = 120)
    $s = ([string]$Value) -replace '[\x00-\x1F\x7F]', ' '
    if ($s.Length -le $Width) { return $s }
    if ($Width -le 3) { return $s.Substring(0, [Math]::Max(0, $Width)) }
    $n = $Width - 3
    if ($n -gt 0 -and [char]::IsHighSurrogate($s[$n - 1])) { $n-- }
    return $s.Substring(0, $n) + '...'
}

function Format-PstCcTable {
    param([object[]]$Folders, [string]$YearsProperty = 'by_year', [string]$TotalProperty = 'items')
    $years = @{}; $unknown = $false; $maxCount = 0L
    foreach ($f in $Folders) {
        $map = $f[$YearsProperty]
        foreach ($k in $map.Keys) { if ($k -eq 'unknown') { $unknown = $true } else { $years[[string]$k] = $true } }
        $maxCount = [Math]::Max($maxCount, [long]$f[$TotalProperty])
    }
    $ys = @($years.Keys | Sort-Object)
    $cell = [Math]::Max(6, $maxCount.ToString('N0', [Globalization.CultureInfo]::InvariantCulture).Length + 1)
    $pathWidth = 32; $capacity = [int][Math]::Floor((120 - $pathWidth - $cell) / $cell)
    $capacity = [Math]::Max(2, $capacity)
    if ($unknown) { $capacity-- }
    $merged = @(); $cutoff = ''
    if ($ys.Count -gt $capacity) {
        $n = $ys.Count - $capacity + 1
        $merged = @($ys | Select-Object -First $n)
        $ys = @($ys | Select-Object -Skip $n)
        $cutoff = [string]$ys[0]
    }
    $labels = @(); if ($merged.Count -gt 0) { $labels += '<' + $cutoff }
    $labels += $ys; if ($unknown) { $labels += '?' }
    $line = 'Folder'.PadRight($pathWidth)
    foreach ($label in $labels) { $line += ([string]$label).PadLeft($cell) }
    $line += 'Total'.PadLeft($cell); Format-PstCcText $line
    foreach ($f in $Folders) {
        $map = $f[$YearsProperty]; $counts = @()
        if ($merged.Count -gt 0) {
            $sum = 0L; foreach ($y in $merged) { if ($map.Contains($y)) { $sum += [long]$map[$y] } }
            $counts += $sum
        }
        foreach ($y in $ys) { $v = 0L; if ($map.Contains($y)) { $v = [long]$map[$y] }; $counts += $v }
        if ($unknown) { $v = 0L; if ($map.Contains('unknown')) { $v = [long]$map['unknown'] }; $counts += $v }
        $line = (Format-PstCcText $f.path ($pathWidth - 1)).PadRight($pathWidth)
        foreach ($v in $counts) { $line += ([long]$v).ToString('N0', [Globalization.CultureInfo]::InvariantCulture).PadLeft($cell) }
        $line += ([long]$f[$TotalProperty]).ToString('N0', [Globalization.CultureInfo]::InvariantCulture).PadLeft($cell)
        Format-PstCcText $line
    }
}

function Format-PstCcNumber {
    param([long]$Value)
    return $Value.ToString('N0', [Globalization.CultureInfo]::InvariantCulture)
}

function Format-PstCcSize {
    param([long]$Bytes)
    $value = [double]$Bytes; $unit = 0
    while ($value -ge 1024 -and $unit -lt 3) { $value /= 1024; $unit++ }
    return $value.ToString('N1', [Globalization.CultureInfo]::InvariantCulture) + ' ' + @('B', 'KB', 'MB', 'GB')[$unit]
}

function Format-PstCcReport {
    param($Report)
    'PST Coverage Check 0.1.0'
    $p = $Report.pst
    if ($p.Contains('items')) {
        Format-PstCcText ('PST: ' + $p.path + ' (' + (Format-PstCcSize $p.size_bytes) + ', Unicode, ' +
            (Format-PstCcNumber $p.items) + ' items, ' + (Format-PstCcNumber $p.folders.Count) + ' folders)')
        $old = 'unknown'; $new = 'unknown'
        if ($null -ne $p.oldest_mail) { $old = $p.oldest_mail.Substring(0, 10) }
        if ($null -ne $p.newest_mail) { $new = $p.newest_mail.Substring(0, 10) }
        'Mail from ' + $old + ' to ' + $new
        ''
        Format-PstCcTable $p.folders
    } else { Format-PstCcText ('PST: ' + $p.path) }
    if ($null -ne $Report.mailbox) {
        $b = $Report.mailbox
        ''; Format-PstCcText ('Mailbox: ' + $b.account + ' (snapshot ' + $b.snapshot_utc + ')')
        'Missing from the PST'; Format-PstCcTable $b.folders 'by_year_missing' 'missing'
        foreach ($m in @($b.missing_sample | Select-Object -First 20)) {
            $date = 'unknown'; if ($null -ne $m.date) { $date = $m.date.Substring(0, 10) }
            Format-PstCcText ($date + ' ' + (Format-PstCcText $m.folder 24).PadRight(24) + ' ' +
                (Format-PstCcText $m.from 28).PadRight(28) + ' ' + $m.subject)
        }
        Format-PstCcText ('In PST: ' + (Format-PstCcNumber $b.in_pst) + ' / missing: ' + (Format-PstCcNumber $b.missing) +
            ' / arrived after export: ' + (Format-PstCcNumber $b.after_export) + ' / only in PST: ' + (Format-PstCcNumber $b.only_in_pst))
    }
    ''
    foreach ($f in $Report.findings) {
        $label = @{ error = 'ERROR'; warning = 'WARN'; info = 'INFO' }[$f.severity]
        Format-PstCcText ('[' + $label + '] ' + $f.message)
    }
    'Verdict: ' + $Report.verdict
}

function Invoke-PstCcMain {
    param([object[]]$Arguments, [ref]$ExitCode)
    $script:PstCcFailureCode = 0; $script:PstCcFailureMessage = ''
    $context = $null
    try {
        $options = Read-PstCcArguments $Arguments
        Initialize-PstCcReader
        $inventory = [PstCc010.Reader]::ScanFile($options.Pst)
        $state = $null; $comparison = $null; $mailbox = $null
        if ($options.Mailbox -and -not $inventory.Error) {
            $context = New-PstCcGraphContext $options
            $state = Read-PstCcMailbox $context
            $comparison = [PstCc010.Matching]::Compare($inventory.Mail, $state.Mail, $inventory.LastWriteUtc)
            $mailbox = ConvertTo-PstCcMailbox $state $comparison
            if ($options.MissingCsv) { Write-PstCcCsv $options.MissingCsv $comparison.MissingList }
        }
        $findings = @(Get-PstCcFindings $inventory $state $comparison)
        $verdict = Get-PstCcVerdict $findings
        $report = [ordered]@{ tool = 'PstCoverageCheck'; version = '0.1.0'; verdict = $verdict.Verdict
            pst = (ConvertTo-PstCcInventory $inventory $options.Pst); mailbox = $mailbox; findings = $findings }
        if ($options.Json) { Write-Output (ConvertTo-Json -InputObject $report -Depth 32) }
        else { foreach ($line in @(Format-PstCcReport $report)) { Write-Output ([string]$line) } }
        $ExitCode.Value = [int]$verdict.Exit
    } catch {
        $code = $script:PstCcFailureCode; $message = $script:PstCcFailureMessage
        if ($code -eq 0) {
            if ($null -ne $context) { $code = 4; $message = 'cannot reach Microsoft' }
            else { $code = 3; $message = 'cannot read the file or initialize the reader' }
        }
        [Console]::Error.WriteLine('Error: ' + $message)
        $ExitCode.Value = $code
    } finally {
        if ($null -ne $context) { $context.Access = ''; $context.Refresh = '' }
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    $exitCode = 3
    $savedEncoding = $null; $savedProtocol = $null
    try {
        # ISE and some hosts cannot set console encoding. Dot-sourcing never changes process settings.
        try {
            $savedEncoding = [Console]::OutputEncoding
            [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
        } catch { }
        try {
            $savedProtocol = [Net.ServicePointManager]::SecurityProtocol
            # Keep TLS 1.2 and any already enabled TLS 1.3; remove older protocols.
            $modernTls = ([int]$savedProtocol -band (3072 -bor 12288)) -bor 3072
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]$modernTls
        } catch { }
        Invoke-PstCcMain @($args) ([ref]$exitCode)
    } finally {
        if ($null -ne $savedProtocol) { try { [Net.ServicePointManager]::SecurityProtocol = $savedProtocol } catch { } }
        if ($null -ne $savedEncoding) { try { [Console]::OutputEncoding = $savedEncoding } catch { } }
    }
    exit $exitCode
}
