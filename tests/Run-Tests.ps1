$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
$root = Split-Path -Parent $PSScriptRoot
$tool = Join-Path $root 'PstCoverageCheck.ps1'
. $tool
$readerLoadOutput = @(& { Initialize-PstCcReader } 3>&1)
# Loading twice must preserve the already compiled versioned type.
. $tool
Initialize-PstCcReader

$script:total = 0; $script:passed = 0
function Assert-True { param([bool]$Condition) if (-not $Condition) { throw 'assertion failed' } }
function Assert-Equal { param($Actual, $Expected) if ($Actual -cne $Expected) { throw 'values differ' } }
function Test-Case {
    param([string]$Name, [scriptblock]$Run)
    $script:total++
    try { & $Run; $script:passed++; [Console]::WriteLine('PASS ' + $Name) }
    catch { [Console]::WriteLine('FAIL ' + $Name + ' (line ' + $_.InvocationInfo.ScriptLineNumber + ': ' + $_.Exception.Message + ')') }
}
function Assert-Failure {
    param([scriptblock]$Run, [int]$Code)
    $script:PstCcFailureCode = 0
    $caught = $false
    try { & $Run | Out-Null } catch { $caught = $true }
    Assert-True $caught
    Assert-Equal $script:PstCcFailureCode $Code
}
function New-TestMail {
    param([string]$Id = '', [string]$Subject = 'subject', [string]$Time = '2020-01-02T12:00:00Z', [string]$Folder = 'Inbox')
    $m = New-Object PstCc010.Mail
    $m.Id = $Id; $m.Subject = $Subject; $m.Folder = $Folder
    if ($Time) { $m.Time = ConvertFrom-PstCcGraphDate $Time }
    return $m
}
function Compare-TestMail {
    param([object[]]$Pst, [object[]]$Box)
    $a = New-Object 'System.Collections.Generic.List[PstCc010.Mail]'
    $b = New-Object 'System.Collections.Generic.List[PstCc010.Mail]'
    foreach ($m in $Pst) { $a.Add($m) }; foreach ($m in $Box) { $b.Add($m) }
    return [PstCc010.Matching]::Compare($a, $b)
}

# Reflection lets tests lower private ceilings without adding production test hooks.
function New-TestReader {
    param([byte[]]$Bytes)
    $stream = New-Object IO.MemoryStream -ArgumentList (,$Bytes)
    $flags = [Reflection.BindingFlags]'Instance,NonPublic'
    return [Activator]::CreateInstance([PstCc010.Reader], $flags, $null, [object[]]@($stream.psobject.BaseObject, $false), $null)
}
function Set-TestReaderField {
    param($Reader, [string]$Name, [long]$Value)
    [PstCc010.Reader].GetField($Name, [Reflection.BindingFlags]'Instance,NonPublic').SetValue($Reader, $Value)
}
function Get-TestReaderField {
    param($Reader, [string]$Name)
    return [PstCc010.Reader].GetField($Name, [Reflection.BindingFlags]'Instance,NonPublic').GetValue($Reader)
}
function Invoke-TestReader {
    param($Reader)
    return [PstCc010.Reader].GetMethod('Scan', [Reflection.BindingFlags]'Instance,NonPublic').Invoke($Reader, $null)
}

# A tiny independent in-memory Unicode PST. No fixture files, Python, Outlook or network.
# CRC uses a bit-at-a-time implementation rather than the reader's lookup table.
if ($null -eq ('PstCcTests010.Fixture' -as [type])) {
    Add-Type -Language CSharp -TypeDefinition @'
using System;
using System.Text;
using System.Collections.Generic;
namespace PstCcTests010 {
 public sealed class DeadlineRequest : System.Net.WebRequest {
  // Suppress the obsolete base-constructor warning on modern .NET; instantiated by PowerShell only.
  [Obsolete("Synthetic request for offline deadline tests")]
  public DeadlineRequest() { }
  public readonly System.Threading.ManualResetEvent Aborted=new System.Threading.ManualResetEvent(false);
  public override void Abort() { Aborted.Set(); }
 }
 public static class Fixture {
  static void W16(byte[] b,int p,int v) { Buffer.BlockCopy(BitConverter.GetBytes((ushort)v),0,b,p,2); }
  static void W32(byte[] b,int p,uint v) { Buffer.BlockCopy(BitConverter.GetBytes(v),0,b,p,4); }
  static void W64(byte[] b,int p,ulong v) { Buffer.BlockCopy(BitConverter.GetBytes(v),0,b,p,8); }
  public static uint Crc(byte[] b,int p,int n) {
   uint c=0; for(int j=p;j<p+n;j++) { c^=b[j]; for(int k=0;k<8;k++) c=(c>>1)^((c&1)!=0 ? 0xedb88320U : 0U); } return c;
  }
  static byte[] Heap(int sig,List<byte[]> allocations,uint root) {
   int size=12; foreach(byte[] a in allocations) size+=a.Length;
   int pm=(size+1)&~1; byte[] b=new byte[pm+6+allocations.Count*2];
   W16(b,0,pm); b[2]=0xec; b[3]=(byte)sig; W32(b,4,root); W16(b,pm,allocations.Count);
   int at=12; for(int j=0;j<allocations.Count;j++) { W16(b,pm+4+j*2,at); Buffer.BlockCopy(allocations[j],0,b,at,allocations[j].Length); at+=allocations[j].Length; }
   W16(b,pm+4+allocations.Count*2,at); return b;
  }
  static byte[] Bth(int key,int ent,uint hid) { byte[] b=new byte[8]; b[0]=0xb5; b[1]=(byte)key; b[2]=(byte)ent; W32(b,4,hid); return b; }
  static byte[] Pc(ushort[] ids,ushort[] types,byte[][] values) {
   List<byte[]> a=new List<byte[]>(); byte[] records=new byte[ids.Length*8];
   for(int j=0;j<ids.Length;j++) { a.Add(values[j]); W16(records,j*8,ids[j]); W16(records,j*8+2,types[j]); W32(records,j*8+4,(uint)((j+1)*32)); }
   a.Add(records); a.Add(Bth(2,6,(uint)((ids.Length+1)*32)));
   return Heap(0xbc,a,(uint)((ids.Length+2)*32));
  }
  static byte[] Tc(uint[] ids) {
   byte[] info=new byte[30]; info[0]=0x7c; info[1]=1; W16(info,2,4); W16(info,4,4); W16(info,6,4); W16(info,8,5);
   W32(info,10,64); W32(info,14,128); W32(info,22,0x67f20003); info[28]=4;
   byte[] rec=new byte[ids.Length*8], matrix=new byte[ids.Length*5];
   for(int j=0;j<ids.Length;j++) { W32(rec,j*8,ids[j]); W32(rec,j*8+4,(uint)j); W32(matrix,j*5,ids[j]); matrix[j*5+4]=128; }
   return Heap(0x7c,new List<byte[]> { info,Bth(4,4,ids.Length==0 ? 0U : 96U),rec,matrix },32);
  }
  static readonly byte[] EncodeTable=new byte[] {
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
  static readonly byte[] SwapTable=new byte[] {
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
  public static byte[] Build(int encoding,int damage) {
   return Build(encoding,damage,0);
  }
  public static byte[] Build(int encoding,int damage,int propertyCase) {
   // damage: 1 block CRC, 2 NBT cycle, 3 folder cycle, 4 property BTH cycle,
   // 5 block BID, 6 header CRC, 7 exaggerated XBLOCK, 8 truncated file,
   // 9 data-tree cycle, 10 BBT cycle, 11 contents CRC, 12 hierarchy CRC,
   // 13 message CRC plus hierarchy CRC, 14 both table CRCs.
    uint[] nids=propertyCase==13 ? new uint[]{0x21,0x8022,0x802d,0x802e,0x200004,0x200024} :
     new uint[]{0x21,0x8022,0x802d,0x802e,0x200004};
   byte[] entry=new byte[24]; W32(entry,20,0x8022);
    ushort[] tags={0x001a,0x0037,0x0039,0x0c1a,0x0c1f,0x0e06,0x0e08,0x1035,0x5d01};
    ushort[] types={31,31,64,31,31,64,20,31,31};
    byte[] time=BitConverter.GetBytes(new DateTime(2020,1,2,12,0,0,DateTimeKind.Utc).ToFileTimeUtc());
    byte[][] values={Encoding.Unicode.GetBytes("IPM.Note"),Encoding.Unicode.GetBytes("Test mail"),new byte[8],
     new byte[0],new byte[0],time,BitConverter.GetBytes(Int64.MaxValue),Encoding.Unicode.GetBytes("<a@b>"),new byte[0]};
    if(propertyCase==2) { values[5]=BitConverter.GetBytes(Int64.MaxValue); values[2]=time; }
    if(propertyCase==3) values[5]=new byte[8];
    if(propertyCase==4) for(int j=0;j<types.Length;j++) types[j]=0x14; // Never dereference these odd-typed values.
    if(propertyCase==5 || propertyCase==11) {
     types[0]=types[1]=types[7]=30; values[0]=Encoding.ASCII.GetBytes("IPM.Note"); values[7]=Encoding.ASCII.GetBytes("<a@b>");
     values[1]=propertyCase==5 ? new byte[]{67,97,102,233} : new byte[]{128};
    }
    if(propertyCase==6) values[1]=Encoding.Unicode.GetBytes("\u0001\u0004RE: hello");
    if(propertyCase==7) values[0]=Encoding.Unicode.GetBytes("IPM.Sharing");
    if(propertyCase==8) values[5]=BitConverter.GetBytes(new DateTime(9001,1,1,0,0,0,DateTimeKind.Utc).ToFileTimeUtc());
    if(propertyCase==9) values[5]=BitConverter.GetBytes(-1L);
    if(propertyCase==10) values[5]=BitConverter.GetBytes(Int64.MaxValue);
    if(propertyCase==12) { values[5]=new byte[8]; types[2]=31; }
    // Each sender field may be malformed independently; SMTP precedes the legacy address.
    if(propertyCase>=14 && propertyCase<=17) {
     values[3]=Encoding.Unicode.GetBytes("Sender"); values[4]=Encoding.Unicode.GetBytes("legacy@example.test");
     values[8]=Encoding.Unicode.GetBytes("smtp@example.test");
     if(propertyCase<=16) values[propertyCase==14 ? 3 : (propertyCase==15 ? 8 : 4)]=new byte[]{97,98,99};
     if(propertyCase==16) values[8]=new byte[0];
    }
    if(propertyCase==18) values[1]=new byte[]{97,98,99};
    if(propertyCase==19) values[5]=new byte[]{97,98,99};
    if(propertyCase==20) values[0]=new byte[]{97,98,99};
    if(propertyCase==21) values[7]=new byte[]{97,98,99};
    if(propertyCase==22) { values[3]=Encoding.Unicode.GetBytes("Name"); values[4]=Encoding.Unicode.GetBytes("legacy@example.test"); }
    byte[] msg=Pc(tags,types,values);
   if(damage==4) {
    byte[] index=new byte[6]; W32(index,2,32);
    byte[] header=Bth(2,6,32); header[3]=1;
    msg=Heap(0xbc,new List<byte[]> { index,header },64);
   }
    List<byte[]> payload=new List<byte[]> { Pc(new ushort[]{0x3001,0x35e0},new ushort[]{31,258},new byte[][]{Encoding.Unicode.GetBytes("Tiny"),entry}),
    Pc(new ushort[]{0x3001},new ushort[]{31},new byte[][]{Encoding.Unicode.GetBytes("Top")}),
     Tc(damage==3 ? new uint[]{0x8022} : new uint[0]),Tc(propertyCase==13 ? new uint[]{0x200004,0x200024} : new uint[]{0x200004}),msg };
    if(propertyCase==13) payload.Add(msg);
    if(propertyCase==23) {
     nids=new uint[]{0x21,0x8022,0x802d,0x802e,0x8042,0x804d,0x804e,0x200004};
     payload[2]=Tc(new uint[]{0x8042}); payload[3]=Tc(new uint[0]); payload.RemoveAt(4);
     payload.Add(Pc(new ushort[]{0x3001},new ushort[]{31},new byte[][]{Encoding.Unicode.GetBytes("\u05d3\u05d5\u05d0\u05e8 \ud83d\ude00")}));
     payload.Add(Tc(new uint[0])); payload.Add(Tc(new uint[]{0x200004})); payload.Add(msg);
    }
    byte[] file=new byte[12288]; int at=4096; int[] offsets=new int[nids.Length], sizes=new int[nids.Length];
    for(int j=0;j<nids.Length;j++) {
    byte[] data=(byte[])payload[j].Clone();
    if(encoding==1) for(int k=0;k<data.Length;k++) data[k]=EncodeTable[data[k]];
    if(encoding==2) {
     byte[] inverse=new byte[256]; for(int k=0;k<256;k++) inverse[EncodeTable[k]]=(byte)k;
     int word=4+j*4;
     for(int k=0;k<data.Length;k++) {
      int x=(data[k]+word)&255; x=EncodeTable[x]; x=(x+(word>>8))&255; x=SwapTable[x];
      x=(x-(word>>8))&255; x=inverse[x]; data[k]=(byte)((x-word)&255); word=(word+1)&65535;
     }
    }
    int full=(data.Length+79)/64*64; offsets[j]=at; sizes[j]=data.Length;
    Buffer.BlockCopy(data,0,file,at,data.Length); W16(file,at+full-16,data.Length); W32(file,at+full-12,Crc(data,0,data.Length)); W64(file,at+full-8,(ulong)(4+j*4));
    at+=full;
   }
   int nb=8192, bb=8704;
    for(int j=0;j<nids.Length;j++) { W64(file,nb+j*32,nids[j]); W64(file,nb+j*32+8,(ulong)(4+j*4));
    W64(file,bb+j*24,(ulong)(4+j*4)); W64(file,bb+j*24+8,(ulong)offsets[j]); W16(file,bb+j*24+16,sizes[j]); }
    foreach(int page in new int[]{nb,bb}) { file[page+488]=(byte)nids.Length; file[page+489]=(byte)(page==nb ? 15 : 20); file[page+490]=(byte)(page==nb ? 32 : 24);
    file[page+496]=(byte)(page==nb ? 0x81 : 0x80); file[page+497]=file[page+496]; W64(file,page+504,(ulong)(page==nb ? 1 : 2)); }
   if(damage==2) { file[nb+488]=1; file[nb+490]=24; file[nb+491]=1; W64(file,nb,0); W64(file,nb+8,1); W64(file,nb+16,(ulong)nb); }
   if(damage==10) { file[bb+488]=1; file[bb+490]=24; file[bb+491]=1; W64(file,bb,0); W64(file,bb+8,2); W64(file,bb+16,(ulong)bb); }
   foreach(int page in new int[]{nb,bb}) W32(file,page+500,Crc(file,page,496));
   file[0]=0x21; file[1]=0x42; file[2]=0x44; file[3]=0x4e; W16(file,8,0x4d53); W16(file,10,23);
   W64(file,0xb8,(ulong)file.Length); W64(file,0xd8,1); W64(file,0xe0,(ulong)nb); W64(file,0xe8,2); W64(file,0xf0,(ulong)bb); file[0x201]=(byte)encoding;
   if(damage==1 || damage==13) file[offsets[4]+20]^=255;
   if(damage==11 || damage==14) file[offsets[3]+20]^=255;
   if(damage==12 || damage==13 || damage==14) file[offsets[2]+20]^=255;
   if(damage==5) { int full=(sizes[4]+79)/64*64; file[offsets[4]+full-8]^=4; }
   if(damage==7 || damage==9) {
    // Store points to a forged internal block with a wildly inflated count.
    W64(file,nb+8,6); W64(file,bb,6); file[offsets[0]]=1; file[offsets[0]+1]=1; W16(file,offsets[0]+2,damage==7 ? 65535 : 1);
    if(damage==9) W64(file,offsets[0]+8,6);
    int full=(sizes[0]+79)/64*64; W64(file,offsets[0]+full-8,6); W32(file,offsets[0]+full-12,Crc(file,offsets[0],sizes[0]));
    W32(file,nb+500,Crc(file,nb,496)); W32(file,bb+500,Crc(file,bb,496));
   }
   W32(file,4,Crc(file,8,471)); if(damage==6) file[64]^=1;
   if(damage==8) Array.Resize(ref file,6000);
   return file;
  }
  static void Page(byte[] file,int at,int type,ulong bid,int level,int size,int count) {
   file[at+488]=(byte)count; file[at+489]=(byte)(488/size); file[at+490]=(byte)size; file[at+491]=(byte)level;
   file[at+496]=file[at+497]=(byte)type; W64(file,at+504,bid); W32(file,at+500,Crc(file,at,496));
  }
  static ulong NidKey(uint nid,int index,bool junk) {
   // Include the sign bit and descend as the actual NIDs ascend.
   return (junk ? (0xffffffffUL-(ulong)index*0x20000000UL)<<32 : 0UL)|nid;
  }
  public static byte[] NbtNidJunk(bool indexed,bool leafJunk,bool indexJunk) {
   byte[] file=Build(0,0); int nb=8192;
   for(int j=0;j<5;j++) W64(file,nb+j*32,NidKey(BitConverter.ToUInt32(file,nb+j*32),j,leafJunk));
   if(indexed) {
    // Two leaf pages, reached through NBT BTENTRY keys with independent junk.
    Buffer.BlockCopy(file,nb,file,9216,3*32); Buffer.BlockCopy(file,nb+3*32,file,9728,2*32);
    Page(file,9216,0x81,3,0,32,3); Page(file,9728,0x81,4,0,32,2); Array.Clear(file,nb,512);
    W64(file,nb,NidKey(0x21,0,indexJunk)); W64(file,nb+8,3); W64(file,nb+16,9216);
    W64(file,nb+24,NidKey(0x802e,1,indexJunk)); W64(file,nb+32,4); W64(file,nb+40,9728);
    Page(file,nb,0x81,1,1,24,2);
   } else Page(file,nb,0x81,1,0,32,5);
   return file;
  }
  static void RefreshBlock(byte[] file,int index) {
   int rec=8704+index*24, at=(int)BitConverter.ToUInt64(file,rec+8), size=BitConverter.ToUInt16(file,rec+16);
   int full=(size+79)/64*64; W32(file,at+full-12,Crc(file,at,size));
  }
  static void AddBlock(byte[] file,ref int at,int index,ulong bid,byte[] data) {
   int full=(data.Length+79)/64*64, rec=8704+index*24;
   Buffer.BlockCopy(data,0,file,at,data.Length); W16(file,at+full-16,data.Length);
   W32(file,at+full-12,Crc(data,0,data.Length)); W64(file,at+full-8,bid);
   W64(file,rec,bid); W64(file,rec+8,(ulong)at); W16(file,rec+16,data.Length); at+=full;
  }
  static byte[] SubEntries(bool index,int first,int count,bool junk) {
   int size=index ? 16 : 24; byte[] data=new byte[8+count*size];
   data[0]=2; data[1]=(byte)(index ? 1 : 0); W16(data,2,count); W32(data,4,0xa5a5a5a5); // dwPadding is ignored.
   for(int j=0;j<count;j++) {
    int n=index ? j*2 : first+j;
    ulong key=NidKey((uint)(0x3f+n*32),n,junk);
    if(index && junk) key &= 0x7fffffffffffffffUL; // Branch junk differs from leaf junk.
    W64(data,8+j*size,key);
    W64(data,16+j*size,(ulong)(index ? 42+j*4 : 24+n*4));
   }
   return data;
  }
  public static byte[] SubnodeNidJunk(bool indexed,bool leafJunk,bool indexJunk) {
   byte[] file=Build(0,0); Array.Resize(ref file,16384); int at=12288, count=5;
   byte[] matrix=new byte[5]; W32(matrix,0,0x200004); matrix[4]=128;
   byte[][] data={matrix,Encoding.Unicode.GetBytes("Sender"),Encoding.Unicode.GetBytes("<subnode@x>"),Encoding.Unicode.GetBytes("Subnode subject")};
   for(int j=0;j<data.Length;j++) AddBlock(file,ref at,count++,(ulong)(24+j*4),data[j]);
   AddBlock(file,ref at,count++,42,SubEntries(false,0,indexed ? 2 : 4,leafJunk));
   if(indexed) {
    AddBlock(file,ref at,count++,46,SubEntries(false,2,2,leafJunk));
    AddBlock(file,ref at,count++,50,SubEntries(true,0,2,indexJunk));
   }
   ulong root=indexed ? 50UL : 42UL;
   // Contents reads the first leaf; subject and id read the second; sender reads the first.
   int contents=(int)BitConverter.ToUInt64(file,8704+3*24+8);
   W32(file,contents+12+14,0x3f); W64(file,8192+3*32+16,root); RefreshBlock(file,3);
   int msg=(int)BitConverter.ToUInt64(file,8704+4*24+8), pm=BitConverter.ToUInt16(file,msg);
   int records=BitConverter.ToUInt16(file,msg+pm+4+9*2);
   W32(file,msg+records+1*8+4,0x9f); W32(file,msg+records+3*8+4,0x5f); W32(file,msg+records+7*8+4,0x7f);
   W64(file,8192+4*32+16,root); RefreshBlock(file,4);
   Page(file,8192,0x81,1,0,32,5); Page(file,8704,0x80,2,0,24,count);
   W64(file,0xb8,(ulong)file.Length); W32(file,4,Crc(file,8,471)); return file;
  }
  public static byte[] HighBids(bool indexed) {
   byte[] file=Build(0,0); int bb=8704;
   for(int j=0;j<5;j++) {
    // Every BID has the SAME low DWORD; only the high DWORD distinguishes blocks.
    ulong bid=((ulong)(j+1)<<32)|4UL; int rec=bb+j*24;
    int at=(int)BitConverter.ToUInt64(file,rec+8), size=BitConverter.ToUInt16(file,rec+16);
    W64(file,rec,bid); W64(file,8192+j*32+8,bid); W64(file,at+(size+79)/64*64-8,bid);
   }
   if(indexed) {
    Buffer.BlockCopy(file,bb,file,9216,3*24); Buffer.BlockCopy(file,bb+3*24,file,9728,2*24);
    Page(file,9216,0x80,3,0,24,3); Page(file,9728,0x80,4,0,24,2); Array.Clear(file,bb,512);
    W64(file,bb,(1UL<<32)|4UL); W64(file,bb+8,3); W64(file,bb+16,9216);
    W64(file,bb+24,(4UL<<32)|4UL); W64(file,bb+32,4); W64(file,bb+40,9728);
    Page(file,bb,0x80,2,1,24,2);
   } else Page(file,bb,0x80,2,0,24,5);
   Page(file,8192,0x81,1,0,32,5); return file;
  }
  public static byte[] PaddingJunk() {
   byte[] file=Build(0,0);
   W32(file,0xb4,0xa5a5a5a5); file[0xfd]=0xa5; W16(file,0xfe,0xa5a5); W16(file,0x202,0xa5a5);
   for(int j=0;j<5;j++) {
    W32(file,8192+j*32+28,0xa5a5a5a5); W32(file,8704+j*24+20,0xa5a5a5a5);
    int at=(int)BitConverter.ToUInt64(file,8704+j*24+8), size=BitConverter.ToUInt16(file,8704+j*24+16);
    for(int p=at+size;p<at+(size+79)/64*64-16;p++) file[p]=0xa5;
   }
   for(int p=8192+5*32;p<8192+488;p++) file[p]=0xa5;
   for(int p=8704+5*24;p<8704+488;p++) file[p]=0xa5;
   W32(file,8192+492,0xa5a5a5a5); W32(file,8704+492,0xa5a5a5a5);
   Page(file,8192,0x81,1,0,32,5); Page(file,8704,0x80,2,0,24,5);
   W32(file,4,Crc(file,8,471)); return file;
  }
  public static byte[] BadNidOrder(bool subnode,bool duplicate) {
   byte[] file=subnode ? SubnodeNidJunk(false,true,false) : NbtNidJunk(false,true,false);
   if(subnode) {
    int at=(int)BitConverter.ToUInt64(file,8704+9*24+8);
    W32(file,at+8+24,duplicate ? 0x3fU : 0x1fU); RefreshBlock(file,9);
   } else {
    W32(file,8192+32,duplicate ? 0x21U : 1U); Page(file,8192,0x81,1,0,32,5);
   }
   return file;
  }
  public static byte[] OversizedSender(ushort tag) {
   byte[] file=Build(0,0,17); Array.Resize(ref file,2097152);
   int nb=8192, bb=8704;
   int msg=(int)BitConverter.ToUInt64(file,bb+4*24+8);
   int pm=BitConverter.ToUInt16(file,msg);
   int records=BitConverter.ToUInt16(file,msg+pm+4+9*2);
   for(int j=0;j<9;j++) if(BitConverter.ToUInt16(file,msg+records+j*8)==tag) W32(file,msg+records+j*8+4,0x671f);
   if(tag==0x0c1f) for(int j=0;j<9;j++) if(BitConverter.ToUInt16(file,msg+records+j*8)==0x5d01) W32(file,msg+records+j*8+4,0);
   // A shared 8176-byte leaf repeated 129 times exceeds the per-value ceiling.
   byte[] x=new byte[8+129*8]; x[0]=1; x[1]=1; W16(x,2,129); W32(x,4,129*8176);
   for(int j=0;j<129;j++) W64(x,8+j*8,24);
   byte[] sub=new byte[32]; sub[0]=2; W16(sub,2,1); W64(sub,8,0x671f); W64(sub,16,30);
   byte[][] data={new byte[8176],x,sub}; ulong[] bids={24,30,34}; int at=12288;
   for(int j=0;j<data.Length;j++) {
    int full=(data[j].Length+79)/64*64; Buffer.BlockCopy(data[j],0,file,at,data[j].Length);
    W16(file,at+full-16,data[j].Length); W32(file,at+full-12,Crc(data[j],0,data[j].Length)); W64(file,at+full-8,bids[j]);
    int rec=bb+(5+j)*24; W64(file,rec,bids[j]); W64(file,rec+8,(ulong)at); W16(file,rec+16,data[j].Length); at+=full;
   }
   W64(file,nb+4*32+16,34); file[bb+488]=8;
   int size=BitConverter.ToUInt16(file,bb+4*24+16), msgFull=(size+79)/64*64;
   W32(file,msg+msgFull-12,Crc(file,msg,size));
   foreach(int page in new int[]{nb,bb}) W32(file,page+500,Crc(file,page,496));
   W64(file,0xb8,(ulong)file.Length); W32(file,4,Crc(file,8,471));
   return file;
  }
 }
}
'@ | Out-Null
}

$scratch = Join-Path $PSScriptRoot ('.tmp-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($scratch)
$oldBase = $env:PSTCC_GRAPH_BASE; $oldToken = $env:PSTCC_TEST_TOKEN
$env:PSTCC_GRAPH_BASE = ''; $env:PSTCC_TEST_TOKEN = ''
try {
    $pstPath = Join-Path $scratch 'tiny.pst'
    [IO.File]::WriteAllBytes($pstPath, [PstCcTests010.Fixture]::Build(0, 0))
    Test-Case 'reader compilation emits no output or PowerShell 7 obsolete warnings' {
        Assert-Equal $readerLoadOutput.Count 0
    }
    Test-Case 'dot-sourcing preserves console encoding and TLS settings' {
        $encoding = [Console]::OutputEncoding; $protocol = [Net.ServicePointManager]::SecurityProtocol
        try {
            [Console]::OutputEncoding = [Text.Encoding]::ASCII
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            . $tool
            Assert-Equal ([Console]::OutputEncoding.CodePage) ([Text.Encoding]::ASCII.CodePage)
            Assert-Equal ([Net.ServicePointManager]::SecurityProtocol) ([Net.SecurityProtocolType]::Tls12)
        } finally {
            [Net.ServicePointManager]::SecurityProtocol = $protocol
            [Console]::OutputEncoding = $encoding
        }
    }
    Test-Case 'manual argument parsing and switches' {
        $o = Read-PstCcArguments @('-Pst', $pstPath, '-Json', '-Mailbox', '-Tenant', 'consumers')
        Assert-True ($o.Json -and $o.Mailbox); Assert-Equal $o.Tenant 'consumers'
    }
    Test-Case 'usage rejects absent PST, unknown, duplicate, missing value and dependent switches' {
        foreach ($a in @(@(), @('-Frobnicate'), @('-Pst'), @('-Pst', $pstPath, '-Pst', $pstPath),
            @('-Pst', $pstPath, '-Tenant', 'common'), @('-Pst', $pstPath, '-MissingCsv', 'x.csv'),
            @('-Pst', (Join-Path $scratch 'absent.pst')))) {
            Assert-Failure { Read-PstCcArguments $a } 3
        }
    }
    Test-Case 'relative, home and drive-root paths' {
        Assert-Equal (Resolve-PstCcPath '.') (Get-Location).ProviderPath
        Assert-Equal (Resolve-PstCcPath '~') ([IO.Path]::GetFullPath($HOME))
        Assert-Equal (Resolve-PstCcPath '~/sample.pst') (Join-Path $HOME 'sample.pst')
        $driveRoot = [IO.Path]::GetPathRoot((Get-Location).ProviderPath)
        Assert-Equal (Resolve-PstCcPath '\sample.pst') (Join-Path $driveRoot 'sample.pst')
        Assert-Equal (Resolve-PstCcPath '/sample.pst') (Join-Path $driveRoot 'sample.pst')
    }
    Test-Case 'test hook requires literal loopback host' {
        try {
            foreach ($bad in @('http://localhost:9000', 'https://example.com', 'file:///x')) {
                $env:PSTCC_GRAPH_BASE = $bad
                Assert-Failure { Read-PstCcArguments @('-Pst', $pstPath, '-Mailbox') } 3
            }
            $env:PSTCC_GRAPH_BASE = 'http://127.0.0.1:9000'
            $o = Read-PstCcArguments @('-Pst', $pstPath, '-Mailbox')
            Assert-Equal $o.GraphBase 'http://127.0.0.1:9000'
        } finally { $env:PSTCC_GRAPH_BASE = '' }
    }
    Test-Case 'message ids trim brackets and whitespace case insensitively' {
        Assert-Equal ([PstCc010.Matching]::NormalizeId(' < AbC@X > ')) 'abc@x'
        $r = Compare-TestMail @((New-TestMail '<ABC@X>')) @((New-TestMail ' abc@x ' 'different' '' 'Other'))
        Assert-Equal $r.InPst 1; Assert-Equal $r.Missing 0
    }
    Test-Case 'duplicate ids pair one for one across folders' {
        $r = Compare-TestMail @((New-TestMail 'a')) @((New-TestMail 'a'), (New-TestMail 'a'))
        Assert-Equal $r.InPst 1; Assert-Equal $r.Missing 1
    }
    Test-Case 'fallback trims subject, ignores case and truncates UTC seconds' {
        $r = Compare-TestMail @((New-TestMail '' ' SUBJECT ' '2020-01-02T12:00:00.999Z')) @(
            (New-TestMail 'a' 'subject' '2020-01-02T06:00:00.001-06:00'))
        Assert-Equal $r.InPst 1
    }
    Test-Case 'different nonempty ids never fallback; no date has no fallback' {
        $r = Compare-TestMail @((New-TestMail 'a'), (New-TestMail '' 'undated' '')) @(
            (New-TestMail 'b'), (New-TestMail '' 'undated' ''))
        Assert-Equal $r.InPst 0; Assert-Equal $r.Missing 2
    }
    Test-Case 'id pairing precedes fallback' {
        $r = Compare-TestMail @((New-TestMail 'a')) @((New-TestMail ''), (New-TestMail 'a'))
        Assert-Equal $r.InPst 1; Assert-Equal $r.MissingList[0].Id ''
    }
    Test-Case 'fallback no-id preference and folder ordering preserve later match' {
        # Mailbox input order is deliberately reversed. Folder A's id-less mail goes first.
        $r = Compare-TestMail @((New-TestMail 'pst-id'), (New-TestMail '')) @(
            (New-TestMail 'box-id' 'subject' '2020-01-02T12:00:00Z' 'Z'),
            (New-TestMail '' 'subject' '2020-01-02T12:00:00Z' 'A'))
        Assert-Equal $r.InPst 1; Assert-Equal $r.MissingList[0].Folder 'Z'
    }
    Test-Case 'fallback ties sort subject ordinal and preserve duplicate multiplicity' {
        $r = Compare-TestMail @((New-TestMail '' 's')) @((New-TestMail 'upper' 'S'), (New-TestMail 'lower' 's'))
        Assert-Equal $r.MissingList[0].Id 'lower'
    }
    Test-Case 'after-export, only-in-PST and empty-PST rules' {
        $r = Compare-TestMail @((New-TestMail 'pst')) @((New-TestMail 'new' 'new' '2021-01-01T00:00:00Z'))
        Assert-Equal $r.AfterExport 1; Assert-Equal $r.OnlyInPst 1; Assert-Equal $r.Missing 0
        $r = Compare-TestMail @() @((New-TestMail 'new'))
        Assert-Equal $r.AfterExport 0; Assert-Equal $r.Missing 1
    }
    Test-Case 'cached-export finding requires every missing time to precede oldest PST mail' {
        $r = Compare-TestMail @((New-TestMail 'pst')) @((New-TestMail 'old' 'old' '2019-01-01T12:00:00Z'))
        Assert-True $r.Cached
        $r = Compare-TestMail @((New-TestMail 'pst')) @((New-TestMail 'old' 'old' ''))
        Assert-True (-not $r.Cached)
        $r = Compare-TestMail @((New-TestMail 'pst')) @((New-TestMail 'different'))
        Assert-True (-not $r.Cached)
    }
    Test-Case 'all Excel formula triggers and embedded quotes' {
        foreach ($s in @('=x', '+x', '-x', '@x', "`tx", "`rx")) { Assert-True ((ConvertTo-PstCcCsvCell $s).StartsWith('"' + "'")) }
        Assert-Equal (ConvertTo-PstCcCsvCell 'a"b') '"a""b"'
    }
    Test-Case 'CSV BOM, column order, local date, sorted rows and atomic completion' {
        $file = Join-Path $scratch 'missing.csv'
        $r = Compare-TestMail @() @((New-TestMail '' 'older' '2019-01-01T00:00:00Z'), (New-TestMail '' '=newer'))
        Write-PstCcCsv $file $r.MissingList
        $bytes = [IO.File]::ReadAllBytes($file)
        Assert-Equal (($bytes[0..2] | ForEach-Object { $_.ToString('x2') }) -join '') 'efbbbf'
        $rows = @([IO.File]::ReadAllLines($file, [Text.Encoding]::UTF8))
        Assert-Equal $rows[0] 'Folder,Received,From,Subject'
        Assert-True ($rows[1].Contains("'=newer")); Assert-True ($rows[2].Contains('older'))
        Assert-True (-not [IO.File]::Exists($file + '.partial'))
        Assert-Failure { Write-PstCcCsv $file @() } 3
        Assert-Equal ([IO.File]::ReadAllBytes($file).Length) $bytes.Length
    }
    Test-Case 'refuse existing partial and remove own partial if promotion fails' {
        $file = Join-Path $scratch 'partial.csv'; $partial = $file + '.partial'
        [IO.File]::WriteAllText($partial, 'keep')
        Assert-Failure { Write-PstCcCsv $file @() } 3
        Assert-Equal ([IO.File]::ReadAllText($partial)) 'keep'
        [IO.File]::Delete($partial)
        $script:racePath = $file
        # The enumerator runs after CreateNew and causes File.Move to fail.
        $enumerable = New-Object 'System.Collections.Generic.List[PstCc010.Mail]'
        $enumerable.Add((New-TestMail))
        # Use a directory at the final path during row formatting to force promotion failure.
        $originalDate = ${function:ConvertTo-PstCcLocalDate}
        try {
            function ConvertTo-PstCcLocalDate { param($Time) [void][IO.Directory]::CreateDirectory($script:racePath); return '' }
            Assert-Failure { Write-PstCcCsv $file $enumerable } 3
            Assert-True (-not [IO.File]::Exists($partial))
        } finally { Set-Item Function:ConvertTo-PstCcLocalDate $originalDate }
    }
    Test-Case 'throttles retry eight times, default delay and maximum delay' {
        $ctx = New-PstCcGraphContext @{ GraphBase = ''; Tenant = 'common' } {
            param($Method, $Url, $Body, $Headers, $OAuth)
            $script:requests++
            if ($script:requests -le 3) {
                $raw = @('', '999', '1')[$script:requests - 1]
                return @{ Status = 429; Headers = @{ 'Retry-After' = $raw }; Body = $null }
            }
            return @{ Status = 200; Headers = @{}; Body = @{ value = @() } }
        } { param($Seconds) [void]$script:delays.Add([int]$Seconds) }
        $script:requests = 0; $script:delays = New-Object 'System.Collections.Generic.List[int]'
        Invoke-PstCcGraphRequest $ctx 'https://graph.microsoft.com/v1.0/me' | Out-Null
        Assert-Equal ($script:delays -join ',') '10,120,1'; Assert-Equal $script:requests 4
        $ctx.Transport = { param($Method, $Url, $Body, $Headers, $OAuth) $script:requests++; return @{ Status = 503; Headers = @{}; Body = $null } }
        $script:requests = 0; $script:delays.Clear()
        Assert-Failure { Invoke-PstCcGraphRequest $ctx 'https://graph.microsoft.com/v1.0/me' } 4
        Assert-Equal $script:requests 9; Assert-Equal $script:delays.Count 8
    }
    Test-Case 'other server errors and connection failures use 2,4,8 delays; denied does not retry' {
        $ctx = New-PstCcGraphContext @{ GraphBase = ''; Tenant = 'common' } {
            param($Method, $Url, $Body, $Headers, $OAuth) $script:requests++; return @{ Status = $script:status; Headers = @{}; Body = $null }
        } { param($Seconds) [void]$script:delays.Add([int]$Seconds) }
        $script:requests = 0; $script:status = 500; $script:delays.Clear()
        Assert-Failure { Invoke-PstCcGraphRequest $ctx 'https://graph.microsoft.com/v1.0/me' } 4
        Assert-Equal ($script:delays -join ',') '2,4,8'; Assert-Equal $script:requests 4
        $script:requests = 0; $script:status = 0; $script:delays.Clear()
        Assert-Failure { Invoke-PstCcGraphRequest $ctx 'https://graph.microsoft.com/v1.0/me' } 4
        Assert-Equal ($script:delays -join ',') '2,4,8'; Assert-Equal $script:requests 4
        Assert-Equal $script:PstCcFailureMessage 'cannot reach Microsoft'
        foreach ($s in @(401, 403)) {
            $script:requests = 0; $script:status = $s; $script:delays.Clear()
            Assert-Failure { Invoke-PstCcGraphRequest $ctx 'https://graph.microsoft.com/v1.0/me' } 4
            Assert-Equal $script:requests 1; Assert-Equal $script:delays.Count 0
        }
    }
    Test-Case '401 refreshes once, replaces access token and then stops' {
        $ctx = New-PstCcGraphContext @{ GraphBase = ''; Tenant = 'common' } {
            param($Method, $Url, $Body, $Headers, $OAuth)
            if ($OAuth) {
                $script:refreshes++
                $scope = 'https://graph.microsoft.com/Mail.ReadBasic https://graph.microsoft.com/User.Read offline_access'
                Assert-True ($Body.Contains('scope=' + [Uri]::EscapeDataString($scope)))
                return @{ Status = 200; Headers = @{}; Body = @{ access_token = 'replacement' } }
            }
            $script:requests++; return @{ Status = 401; Headers = @{}; Body = $null }
        } { param($Seconds) }
        $ctx.Refresh = 'memory-only'; $script:refreshes = 0; $script:requests = 0
        Assert-Failure { Invoke-PstCcGraphRequest $ctx 'https://graph.microsoft.com/v1.0/me' } 4
        Assert-Equal $script:refreshes 1; Assert-Equal $script:requests 2; Assert-Equal $ctx.Access 'replacement'
    }
    Test-Case 'device-code pending and slow-down use the service interval; tokens stay in context' {
        $ctx = New-PstCcGraphContext @{ GraphBase = ''; Tenant = 'common' } {
            param($Method, $Url, $Body, $Headers, $OAuth)
            Assert-Equal $Method 'POST'; Assert-True $OAuth
            if ($Url.EndsWith('/devicecode')) {
                Assert-True ($Body.Contains('Mail.ReadBasic'))
                Assert-True ($Body.Contains('User.Read')); Assert-True ($Body.Contains('offline_access'))
                return @{ Status = 200; Body = @{ device_code = 'synthetic-device'; message = 'Synthetic sign-in instructions'; interval = 1; expires_in = 900 } }
            }
            $script:polls++
            if ($script:polls -eq 1) { return @{ Status = 400; Body = @{ error = 'authorization_pending' } } }
            if ($script:polls -eq 2) { return @{ Status = 400; Body = @{ error = 'slow_down' } } }
            return @{ Status = 200; Body = @{ access_token = 'synthetic-access'; refresh_token = 'synthetic-refresh' } }
        } { param($Seconds) [void]$script:delays.Add([int]$Seconds) }
        $script:polls = 0; $script:delays.Clear()
        $savedErr = [Console]::Error; $capturedErr = New-Object IO.StringWriter
        try {
            [Console]::SetError($capturedErr)
            Connect-PstCcGraph $ctx
        } finally { [Console]::SetError($savedErr) }
        Assert-Equal ($script:delays -join ',') '1,1,6'
        Assert-Equal $ctx.Access 'synthetic-access'; Assert-Equal $ctx.Refresh 'synthetic-refresh'
        Assert-True (-not $capturedErr.ToString().Contains('synthetic-access'))
        Assert-True (-not $capturedErr.ToString().Contains('synthetic-device'))
    }
    Test-Case 'devicecode and token retry transient failures with fresh per-request budgets' {
        $ctx = New-PstCcGraphContext @{ GraphBase = ''; Tenant = 'common' } {
            param($Method, $Url, $Body, $Headers, $OAuth)
            $script:requests++
            if ($script:requests -le 3) {
                if ($script:retryMode -eq 'timeout') { throw (New-Object Net.WebException('synthetic timeout', [Net.WebExceptionStatus]::Timeout)) }
                return @{ Status = [int]$script:retryMode; Headers = @{}; Body = $null }
            }
            return @{ Status = 200; Headers = @{}; Body = @{ access_token = 'synthetic' } }
        } { param($Seconds) [void]$script:delays.Add([int]$Seconds) }
        foreach ($endpoint in @('devicecode', 'token')) {
            foreach ($mode in @('0', '500', '502', '504', 'timeout')) {
                $script:requests = 0; $script:retryMode = $mode; $script:delays.Clear()
                $r = Request-PstCcOAuth $ctx $endpoint @{ client_id = 'synthetic' }
                Assert-Equal $r.Status 200; Assert-Equal $script:requests 4
                Assert-Equal ($script:delays -join ',') '2,4,8'
            }
        }
    }
    Test-Case 'OAuth throttles honor Retry-After and stop at eight retries; other failures stop at three' {
        $ctx = New-PstCcGraphContext @{ GraphBase = ''; Tenant = 'common' } {
            param($Method, $Url, $Body, $Headers, $OAuth)
            $script:requests++
            return @{ Status = $script:status; Headers = @{ 'Retry-After' = '999' }; Body = $null }
        } { param($Seconds) [void]$script:delays.Add([int]$Seconds) }
        foreach ($endpoint in @('devicecode', 'token')) {
            foreach ($status in @(0, 500, 429, 503)) {
                $script:status = $status; $script:requests = 0; $script:delays.Clear()
                $r = Request-PstCcOAuth $ctx $endpoint @{}
                Assert-Equal $r.Status $status
                if ($status -in @(429, 503)) {
                    Assert-Equal $script:requests 9; Assert-Equal $script:delays.Count 8
                    Assert-Equal (@($script:delays | Select-Object -Unique) -join ',') '120'
                } else {
                    Assert-Equal $script:requests 4; Assert-Equal ($script:delays -join ',') '2,4,8'
                }
            }
        }
    }
    Test-Case 'phone sign-in survives devicecode blips and resets retries for each token poll' {
        $ctx = New-PstCcGraphContext @{ GraphBase = ''; Tenant = 'common' } {
            param($Method, $Url, $Body, $Headers, $OAuth)
            if ($Url.EndsWith('/devicecode')) {
                $script:deviceRequests++
                if ($script:deviceRequests -le 2) { return @{ Status = 0; Body = $null } }
                return @{ Status = 200; Body = @{ device_code = 'synthetic'; message = 'Synthetic sign-in'; interval = 1; expires_in = 900 } }
            }
            $script:polls++
            switch ($script:polls % 4) {
                1 { throw (New-Object TimeoutException) }
                2 { return @{ Status = 500; Body = $null } }
                3 { return @{ Status = 0; Body = $null } }
            }
            if ($script:polls -eq 4) { return @{ Status = 400; Body = @{ error = 'authorization_pending' } } }
            return @{ Status = 200; Body = @{ access_token = 'synthetic-access' } }
        } { param($Seconds) [void]$script:delays.Add([int]$Seconds) }
        $script:deviceRequests = 0; $script:polls = 0; $script:delays.Clear()
        $savedErr = [Console]::Error; $err = New-Object IO.StringWriter
        try { [Console]::SetError($err); Connect-PstCcGraph $ctx }
        finally { [Console]::SetError($savedErr); $err.Dispose() }
        Assert-Equal $ctx.Access 'synthetic-access'; Assert-Equal $script:deviceRequests 3; Assert-Equal $script:polls 8
        Assert-Equal ($script:delays -join ',') '2,4,1,2,4,8,1,2,4,8'
    }
    Test-Case 'declined and expired sign-in responses stop immediately without request retries' {
        $ctx = New-PstCcGraphContext @{ GraphBase = ''; Tenant = 'common' } {
            param($Method, $Url, $Body, $Headers, $OAuth)
            if ($Url.EndsWith('/devicecode')) {
                return @{ Status = 200; Body = @{ device_code = 'synthetic'; message = 'Synthetic sign-in'; interval = 1 } }
            }
            $script:polls++
            return @{ Status = 400; Body = @{ error = $script:oauthError } }
        } { param($Seconds) [void]$script:delays.Add([int]$Seconds) }
        $savedErr = [Console]::Error; $err = New-Object IO.StringWriter
        try {
            [Console]::SetError($err)
            foreach ($errorName in @('authorization_declined', 'access_denied', 'expired_token')) {
                $script:oauthError = $errorName; $script:polls = 0; $script:delays.Clear()
                Assert-Failure { Connect-PstCcGraph $ctx } 4
                Assert-Equal $script:polls 1; Assert-Equal ($script:delays -join ',') '1'
                if ($errorName -eq 'expired_token') { Assert-Equal $script:PstCcFailureMessage 'sign-in code expired' }
                else { Assert-Equal $script:PstCcFailureMessage 'sign-in was declined' }
            }
        } finally { [Console]::SetError($savedErr); $err.Dispose() }
    }
    Test-Case 'pagination follows allowed links and rejects repeated links and external hosts' {
        $ctx = New-PstCcGraphContext @{ GraphBase = ''; Tenant = 'common' } {
            param($Method, $Url, $Body, $Headers, $OAuth)
            return @{ Status = 200; Headers = @{}; Body = @{ value = @(@{ id = 'x' }); '@odata.nextLink' = $Url } }
        } { param($Seconds) }
        Assert-Failure { Get-PstCcGraphPages $ctx 'https://graph.microsoft.com/v1.0/me/mailFolders' } 4
        foreach ($url in @('http://graph.microsoft.com/v1.0/me', 'https://evil.example/v1.0/me', 'https://graph.microsoft.com:444/v1.0/me',
            'https://user@graph.microsoft.com/v1.0/me', 'https://graph.microsoft.com/v1.0/me#fragment')) {
            Assert-Failure { Invoke-PstCcGraphRequest $ctx $url } 4
        }
    }
    Test-Case 'mailbox listing, changed count, matching and JSON projection with fake transport' {
        $ctx = New-PstCcGraphContext @{ GraphBase = ''; Tenant = 'common' } {
            param($Method, $Url, $Body, $Headers, $OAuth)
            Assert-Equal $Method 'GET'
            if ($Url.EndsWith('/me')) { return @{ Status = 200; Body = @{ mail = 'synthetic@example.test' } } }
            if ($Url.Contains('/childFolders?')) { return @{ Status = 200; Body = @{ value = @() } } }
            if ($Url.Contains('/messages?')) {
                return @{ Status = 200; Body = @{ value = @(
                    @{ internetMessageId = 'old'; subject = 'old subject'; receivedDateTime = '2019-01-02T12:00:00Z'; from = @{ emailAddress = @{ name = 'Sender'; address = 'a@example.test' } } },
                    @{ internetMessageId = 'new'; subject = 'new subject'; sentDateTime = '2021-01-02T12:00:00Z' }) } }
            }
            return @{ Status = 200; Body = @{ value = @(@{ id = 'folder'; displayName = 'Inbox'; totalItemCount = 3; childFolderCount = 0 }) } }
        } { param($Seconds) }
        $ctx.TestHook = $true; $ctx.Access = 'fake'
        $state = Read-PstCcMailbox $ctx
        Assert-Equal $state.Changed.Count 1; Assert-Equal $state.Changed[0] 'Inbox'
        $p = New-Object 'System.Collections.Generic.List[PstCc010.Mail]'; $p.Add((New-TestMail 'pst'))
        $r = [PstCc010.Matching]::Compare($p, $state.Mail)
        $b = ConvertTo-PstCcMailbox $state $r
        Assert-Equal $b.messages 2; Assert-Equal $b.missing 1; Assert-Equal $b.after_export 1
        Assert-Equal $b.folders.Count 1; Assert-Equal $b.folders[0].missing 1
        Assert-Equal $b.missing_sample.Count 1; Assert-Equal $b.missing_sample[0].from 'Sender <a@example.test>'
        Assert-Equal $b.account 'synthetic@example.test'
    }
    Test-Case 'all readable classes match but only mail affects inventory, date bounds and only-in-PST' {
        $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::Build(0, 0, 7))
        Assert-True (-not $inv.Damaged); Assert-Equal $inv.Items 1; Assert-Equal $inv.MailItems 0
        Assert-Equal $inv.Folders[0].Classes['IPM.Sharing'] 1; Assert-Equal $inv.Mail.Count 1
        Assert-Equal $inv.Oldest $null; Assert-Equal $inv.Newest $null
        $box = New-Object 'System.Collections.Generic.List[PstCc010.Mail]'
        $box.Add((New-TestMail '<a@b>'))
        $r = [PstCc010.Matching]::Compare($inv.Mail, $box)
        Assert-Equal $r.InPst 1; Assert-Equal $r.OnlyInPst 0
        $box.Clear(); $box.Add((New-TestMail 'different' 'later' '2021-01-01T00:00:00Z'))
        $r = [PstCc010.Matching]::Compare($inv.Mail, $box)
        Assert-Equal $r.OnlyInPst 0; Assert-Equal $r.AfterExport 0; Assert-True (-not $r.Cached)
    }
    Test-Case 'after-export estimate uses file mtime plus one day, includes boundary and ignores far future' {
        $p = New-Object 'System.Collections.Generic.List[PstCc010.Mail]'
        $p.Add((New-TestMail 'normal')); $p.Add((New-TestMail 'junk' 'future' '2090-01-01T00:00:00Z'))
        $b = New-Object 'System.Collections.Generic.List[PstCc010.Mail]'
        $b.Add((New-TestMail 'new' 'arrival' '2020-01-03T12:00:01Z'))
        $write = (ConvertFrom-PstCcGraphDate '2020-01-01T12:00:00Z')
        $r = [PstCc010.Matching]::Compare($p, $b, $write)
        Assert-Equal $r.AfterExport 1; Assert-Equal $r.Missing 0
        $p.RemoveAt(0)
        $r = [PstCc010.Matching]::Compare($p, $b, $write)
        Assert-Equal $r.AfterExport 0; Assert-Equal $r.Missing 1
        [IO.File]::SetLastWriteTimeUtc($pstPath, $write)
        Assert-Equal ([PstCc010.Reader]::ScanFile($pstPath)).LastWriteUtc $write
    }
    Test-Case 'JSON strings, ISO-like subjects, escapes, arrays and primitive types stay exact' {
        $j = [PstCc010.JsonReader]::Parse('{"subject":"2024-02-03T04:05:06Z","name":"\u0041\t\"\\","value":[null,true,false,12,-1.5e2],"empty":[]}')
        Assert-True ($j['subject'] -is [string]); Assert-Equal $j['subject'] '2024-02-03T04:05:06Z'
        Assert-Equal $j['name'] ("A`t" + '"\')
        Assert-Equal $j['value'].Length 5; Assert-Equal $j['value'][0] $null
        Assert-Equal $j['value'][1] $true; Assert-Equal $j['value'][2] $false
        Assert-Equal $j['value'][3] 12; Assert-Equal $j['value'][4] -150
        Assert-Equal $j['empty'].Length 0
        foreach ($bad in @('{"x":1,"x":2}', '[1,]', '01', '{"x":"unterminated}', '[true] trailing', ('[' * 66 + '0' + ']' * 66))) {
            $caught = $false; try { [PstCc010.JsonReader]::Parse($bad) | Out-Null } catch { $caught = $true }
            Assert-True $caught
        }
    }
    Test-Case 'messages are projected before next page; hidden children requested despite zero child count' {
        $script:projectedBeforeNext = $false; $script:childRequests = 0
        $script:nextUrl = 'https://graph.microsoft.com/v1.0/me/mailfolders(''parent'')/messages?$skiptoken=opaque&$select=subject,parentFolderId'
        $ctx = New-PstCcGraphContext @{ GraphBase = ''; Tenant = 'common' } {
            param($Method, $Url, $Body, $Headers, $OAuth)
            if ($Url.EndsWith('/me')) { return @{ Status = 403; Body = $null } }
            if ($Url -ceq $script:nextUrl) {
                $script:projectedBeforeNext = $State.Mail.Count -eq 1
                return @{ Status = 200; Body = @{ value = @(@{ subject = 'second'; internetMessageId = '<B>' }) } }
            }
            if ($Url.Contains('/messages?')) {
                Assert-True (-not $Url.Contains('isDraft'))
                if ($Url.Contains('/parent/')) {
                    $json = '{"value":[{"subject":"2024-02-03T04:05:06Z","internetMessageId":" <A> ","parentFolderId":"not-retained","body":"not-retained"}]}'
                    $page = [PstCc010.JsonReader]::Parse($json); $page['@odata.nextLink'] = $script:nextUrl
                    return @{ Status = 200; Body = $page }
                }
                return @{ Status = 200; Body = @{ value = @() } }
            }
            if ($Url.Contains('/childFolders?')) {
                $script:childRequests++
                if ($Url.Contains('/parent/')) { return @{ Status = 200; Body = @{ value = @(@{ id = 'hidden'; displayName = 'Hidden'; totalItemCount = 0 }) } } }
                return @{ Status = 200; Body = @{ value = @() } }
            }
            return @{ Status = 200; Body = @{ value = @(@{ id = 'parent'; displayName = 'Inbox'; totalItemCount = 2; childFolderCount = 0 }) } }
        } { param($Seconds) }
        $ctx.TestHook = $true
        $state = Read-PstCcMailbox $ctx
        Assert-True $script:projectedBeforeNext; Assert-Equal $script:childRequests 2
        Assert-Equal $state.Account $null; Assert-Equal $state.Folders.Count 2; Assert-Equal $state.Changed.Count 0
        Assert-Equal $state.Folders[1].path 'Inbox/Hidden'; Assert-Equal $state.Mail.Count 2
        Assert-Equal $state.Mail[0].Id 'a'; Assert-Equal $state.Mail[0].Subject '2024-02-03T04:05:06Z'
        Assert-True ($null -eq $state.Mail[0].PSObject.Properties['body'])
        $b = ConvertTo-PstCcMailbox $state (Compare-TestMail @() @($state.Mail.ToArray()))
        Assert-True ((ConvertTo-Json -InputObject $b -Depth 32) -match '"account"\s*:\s*null')
    }
    Test-Case 'account lookup failures are optional for every HTTP status and network failure' {
        $ctx = New-PstCcGraphContext @{ GraphBase = ''; Tenant = 'common' } {
            param($Method, $Url, $Body, $Headers, $OAuth)
            if ($Url.EndsWith('/me')) { return @{ Status = $script:meStatus; Body = $null } }
            return @{ Status = 200; Body = @{ value = @() } }
        } { param($Seconds) }
        $ctx.TestHook = $true
        foreach ($status in @(0, 301, 400, 401, 403, 404, 429, 500, 503)) {
            $script:meStatus = $status
            Assert-Equal (Read-PstCcMailbox $ctx).Account $null
        }
    }
    Test-Case 'same-origin links accept Graph paths and arbitrary query while foreign links are never requested' {
        $script:requests = 0
        $ctx = New-PstCcGraphContext @{ GraphBase = 'http://127.0.0.1:9000'; Tenant = 'common' } {
            param($Method, $Url, $Body, $Headers, $OAuth)
            $script:requests++
            return @{ Status = 200; Body = @{ value = @(); '@odata.nextLink' = 'http://127.0.0.1:9001/v1.0/users(''u-1'')/mailFolders?$skiptoken=x' } }
        } { param($Seconds) }
        Assert-PstCcGraphUrl $ctx 'http://127.0.0.1:9000/v1.0/users(''u-1'')/mailFolders?$skiptoken=anything&custom=query'
        Assert-Failure { Get-PstCcGraphPages $ctx 'http://127.0.0.1:9000/v1.0/me/mailFolders' } 4
        Assert-Equal $script:requests 1
        Assert-Equal $script:PstCcFailureMessage 'Microsoft Graph returned an unexpected link'
    }
    Test-Case 'timeouts and thrown connection failures retry three times and can recover' {
        $script:requests = 0; $script:delays.Clear()
        $ctx = New-PstCcGraphContext @{ GraphBase = ''; Tenant = 'common' } {
            param($Method, $Url, $Body, $Headers, $OAuth)
            $script:requests++
            if ($script:requests -le 3) { throw (New-Object Net.WebException('synthetic timeout', [Net.WebExceptionStatus]::Timeout)) }
            return @{ Status = 200; Body = @{ value = @() } }
        } { param($Seconds) [void]$script:delays.Add([int]$Seconds) }
        Invoke-PstCcGraphRequest $ctx 'https://graph.microsoft.com/v1.0/me' | Out-Null
        Assert-Equal $script:requests 4; Assert-Equal ($script:delays -join ',') '2,4,8'
    }
    Test-Case 'HTTP transport uses 100-second timeouts, system proxy credentials and no redirects' {
        $r = New-PstCcHttpRequest 'GET' 'https://graph.microsoft.com/v1.0/me' @{}
        Assert-Equal $r.Timeout 100000; Assert-Equal $r.ReadWriteTimeout 100000
        Assert-True (-not $r.AllowAutoRedirect); Assert-True ($null -ne $r.Proxy)
        Assert-True ([object]::ReferenceEquals($r.Proxy.Credentials, [Net.CredentialCache]::DefaultCredentials))
        $r.Abort()
    }
    Test-Case 'request deadline aborts an outstanding request and disposal cancels the timer' {
        $r = New-Object PstCcTests010.DeadlineRequest
        $deadline = New-Object PstCc010.RequestDeadline($r, 10)
        try { Assert-True ($r.Aborted.WaitOne(2000)) }
        finally { $deadline.Dispose(); $r.Aborted.Dispose() }
        $r = New-Object PstCcTests010.DeadlineRequest
        $deadline = New-Object PstCc010.RequestDeadline($r, 1000)
        $deadline.Dispose()
        try { Assert-True (-not $r.Aborted.WaitOne(30)) }
        finally { $r.Aborted.Dispose() }
    }
    Test-Case 'year table merges old years, keeps unknown last and fits 120 columns' {
        $map = [ordered]@{}; foreach ($year in 1980..2026) { $map[[string]$year] = 1 }; $map['unknown'] = 2
        $lines = @(Format-PstCcTable @(@{ path = ('long/' * 30); items = 49; by_year = $map }))
        Assert-True ($lines[0] -match '<\d{4}'); Assert-True ($lines[0] -match '\?\s+Total$')
        foreach ($line in $lines) { Assert-True ($line.Length -le 120) }
    }
    Test-Case 'text sanitizes controls and preserves Unicode without splitting surrogate pairs' {
        Assert-Equal (Format-PstCcText "hello`tworld`n") 'hello world '
        $emoji = [char]::ConvertFromUtf32(0x1f600)
        Assert-Equal (Format-PstCcText ($emoji + 'abc')) ($emoji + 'abc')
        $short = Format-PstCcText ('a' + $emoji + 'long') 5
        Assert-True (-not $short.Contains([string][char]0xd83d))
    }
    Test-Case 'finding order, cached advice, date range and verdict precedence' {
        $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::Build(0, 1))
        $inv.Mail.Add((New-TestMail 'present')); $inv.MailItems = 1; $inv.Damaged = $true
        $r = Compare-TestMail @((New-TestMail 'present')) @((New-TestMail 'old' 'old' '2019-01-01T00:00:00Z'), (New-TestMail 'after' 'after' '2021-01-01T00:00:00Z'))
        $f = @(Get-PstCcFindings $inv @{ Changed = @('Inbox') } $r)
        Assert-Equal ((@($f | ForEach-Object { $_.code })) -join ',') 'PST_DAMAGED,MISSING_MAIL,CACHED_EXPORT_LIKELY,MAILBOX_CHANGED,PST_SUMMARY,AFTER_EXPORT,ONLY_IN_PST'
        Assert-True ($f[2].message.Contains('Download email for the past'))
        Assert-Equal (Get-PstCcVerdict $f).Exit 2
        Assert-Equal (Get-PstCcVerdict @($f | Where-Object { $_.code -eq 'MISSING_MAIL' })).Verdict 'missing'
        Assert-Equal (Get-PstCcVerdict @((New-PstCcFinding 'NO_MAIL' 'warning' 'no mail'))).Exit 1
        Assert-Equal (Get-PstCcVerdict @((New-PstCcFinding 'COMPLETE' 'info' 'every message'))).Exit 0
    }
    Test-Case 'C# CRC independent oracle and standard known bytes' {
        $b = [Text.Encoding]::ASCII.GetBytes('123456789')
        Assert-Equal ([PstCc010.Reader]::Crc($b, 0, $b.Length)) ([PstCcTests010.Fixture]::Crc($b, 0, $b.Length))
        Assert-Equal ([PstCc010.Reader]::Crc([byte[]]@(1), 0, 1)) ([uint32]1996959894)
    }
    Test-Case 'C# header magic, ANSI, unknown versions, short header and CRC' {
        $b = [PstCcTests010.Fixture]::Build(0, 0)
        Assert-Equal ([PstCc010.Reader]::HeaderStatus($b)) ''
        $b[0] = 0; Assert-Equal ([PstCc010.Reader]::HeaderStatus($b)) 'NOT_A_PST'; $b[0] = 0x21
        $b[10] = 14; Assert-Equal ([PstCc010.Reader]::HeaderStatus($b)) 'PST_UNSUPPORTED'
        $b[10] = 99; Assert-Equal ([PstCc010.Reader]::HeaderStatus($b)) 'NOT_A_PST'
        $b[10] = 23; $b[64] = 1; Assert-Equal ([PstCc010.Reader]::HeaderStatus($b)) 'PST_DAMAGED'
        Assert-Equal ([PstCc010.Reader]::HeaderStatus((New-Object byte[] 0))) 'NOT_A_PST'
    }
    Test-Case 'OST versions and WIP are unsupported before CRC checking and name the reason' {
        foreach ($version in @(14, 15, 36, 37, 23)) {
            $bytes = [PstCcTests010.Fixture]::Build(0, 6) # Deliberately invalid CRC.
            $bytes[10] = [byte]$version
            if ($version -eq 23) { $bytes[0x201] = 0x10 }
            Assert-Equal ([PstCc010.Reader]::HeaderStatus($bytes)) 'PST_UNSUPPORTED'
            $inv = [PstCc010.Reader]::ScanBytes($bytes)
            $f = @(Get-PstCcFindings $inv $null $null)
            $reason = 'ANSI'; if ($version -in @(36, 37)) { $reason = 'OST' }; if ($version -eq 23) { $reason = 'Windows Information Protection' }
            Assert-True ($f[0].message.Contains($reason)); Assert-Equal $f.Count 1
            Assert-Equal (Get-PstCcVerdict $f).Exit 2
            $p = ConvertTo-PstCcInventory $inv $pstPath
            Assert-Equal $p.Count 2
        }
    }
    Test-Case 'open errors distinguish Win32 sharing violation from access denied' {
        $sharing = New-Object IO.IOException('synthetic', -2147024864) # 0x80070020
        $denied = New-Object UnauthorizedAccessException
        Assert-Equal ([PstCc010.Reader]::OpenError($sharing)) 'PST_LOCKED'
        Assert-Equal ([PstCc010.Reader]::OpenError($denied)) 'PST_NO_ACCESS'
        $inv = New-Object PstCc010.Inventory; $inv.Error = 'PST_NO_ACCESS'
        $f = @(Get-PstCcFindings $inv $null $null)
        Assert-Equal $f.Count 1; Assert-True ($f[0].message.Contains('permission'))
        Assert-Equal (Get-PstCcVerdict $f).Exit 2
        $handle = New-Object IO.FileStream($pstPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
        try { Assert-Equal ([PstCc010.Reader]::ScanFile($pstPath)).Error 'PST_LOCKED' }
        finally { $handle.Dispose() }
    }
    Test-Case 'PST open refuses shared writers like Outlook and permits concurrent readers' {
        $handle = New-Object IO.FileStream($pstPath, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::ReadWrite)
        try { Assert-Equal ([PstCc010.Reader]::ScanFile($pstPath)).Error 'PST_LOCKED' }
        finally { $handle.Dispose() }
        $handle = New-Object IO.FileStream($pstPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        try {
            $inv = [PstCc010.Reader]::ScanFile($pstPath)
            Assert-Equal $inv.Error ''; Assert-Equal $inv.Items 1
        } finally { $handle.Dispose() }
    }
    Test-Case 'SLENTRY ignores descending high NID bits for table matrices and message properties' {
        $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::SubnodeNidJunk($false, $true, $false))
        Assert-Equal $inv.Error ''; Assert-True (-not $inv.Damaged); Assert-True (-not $inv.Limited)
        Assert-Equal $inv.Items 1; Assert-Equal $inv.MailItems 1; Assert-Equal $inv.Unreadable 0
        Assert-Equal $inv.Mail[0].Subject 'Subnode subject'; Assert-Equal $inv.Mail[0].Id '<subnode@x>'
        Assert-Equal $inv.Mail[0].From 'Sender'; Assert-Equal $inv.Folders[0].Path '(top)'
    }
    Test-Case 'SIENTRY ignores descending high NID bits when choosing either SLBLOCK' {
        $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::SubnodeNidJunk($true, $false, $true))
        Assert-Equal $inv.Error ''; Assert-True (-not $inv.Damaged); Assert-True (-not $inv.Limited)
        Assert-Equal $inv.Items 1; Assert-Equal $inv.MailItems 1; Assert-Equal $inv.Unreadable 0
        Assert-Equal $inv.Mail[0].Subject 'Subnode subject'; Assert-Equal $inv.Mail[0].Id '<subnode@x>'
        Assert-Equal $inv.Mail[0].From 'Sender'
    }
    Test-Case 'SLENTRY and SIENTRY tolerate independent descending junk together' {
        $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::SubnodeNidJunk($true, $true, $true))
        Assert-Equal $inv.Error ''; Assert-True (-not $inv.Damaged); Assert-True (-not $inv.Limited)
        Assert-Equal $inv.Items 1; Assert-Equal $inv.MailItems 1; Assert-Equal $inv.Unreadable 0
        Assert-Equal $inv.Mail[0].Subject 'Subnode subject'; Assert-Equal $inv.Mail[0].Id '<subnode@x>'
        Assert-Equal $inv.Mail[0].From 'Sender'
    }
    Test-Case 'NBTENTRY ignores descending high NID bits in flat and indexed NBTs' {
        foreach ($indexed in @($false, $true)) {
            $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::NbtNidJunk($indexed, $true, $false))
            Assert-Equal $inv.Error ''; Assert-True (-not $inv.Damaged); Assert-True (-not $inv.Limited)
            Assert-Equal $inv.Items 1; Assert-Equal $inv.Unreadable 0; Assert-Equal $inv.DisplayName 'Tiny'
            Assert-Equal $inv.Mail[0].Subject 'Test mail'; Assert-Equal $inv.Mail[0].Id '<a@b>'
        }
    }
    Test-Case 'NBT BTENTRY ignores descending high NID bits when selecting either leaf page' {
        $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::NbtNidJunk($true, $false, $true))
        Assert-Equal $inv.Error ''; Assert-True (-not $inv.Damaged); Assert-True (-not $inv.Limited)
        Assert-Equal $inv.Items 1; Assert-Equal $inv.Unreadable 0; Assert-Equal $inv.DisplayName 'Tiny'
        Assert-Equal $inv.Mail[0].Subject 'Test mail'; Assert-Equal $inv.Mail[0].Id '<a@b>'
    }
    Test-Case 'NBT leaf entries and branch keys tolerate independent descending junk together' {
        $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::NbtNidJunk($true, $true, $true))
        Assert-Equal $inv.Error ''; Assert-True (-not $inv.Damaged); Assert-True (-not $inv.Limited)
        Assert-Equal $inv.Items 1; Assert-Equal $inv.Unreadable 0; Assert-Equal $inv.DisplayName 'Tiny'
        Assert-Equal $inv.Mail[0].Subject 'Test mail'; Assert-Equal $inv.Mail[0].Id '<a@b>'
    }
    Test-Case 'BBT leaf and branch keys and block BIDs retain distinct high DWORDs' {
        foreach ($indexed in @($false, $true)) {
            $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::HighBids($indexed))
            Assert-Equal $inv.Error ''; Assert-True (-not $inv.Damaged); Assert-True (-not $inv.Limited)
            Assert-Equal $inv.Items 1; Assert-Equal $inv.Unreadable 0
            Assert-Equal $inv.Mail[0].Subject 'Test mail'; Assert-Equal $inv.Mail[0].Id '<a@b>'
        }
    }
    Test-Case 'header, NBT, BBT and page reserved fields and unused bytes are ignored' {
        $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::PaddingJunk())
        Assert-Equal $inv.Error ''; Assert-True (-not $inv.Damaged); Assert-True (-not $inv.Limited)
        Assert-Equal $inv.Items 1; Assert-Equal $inv.Unreadable 0; Assert-Equal $inv.Mail[0].Subject 'Test mail'
    }
    Test-Case 'duplicate or descending low NID bits still damage NBT and subnode trees' {
        foreach ($subnode in @($false, $true)) {
            foreach ($duplicate in @($false, $true)) {
                $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::BadNidOrder($subnode, $duplicate))
                Assert-True $inv.Damaged; Assert-True (-not $inv.Limited); Assert-Equal $inv.Items 0
            }
        }
    }
    Test-Case 'structural damage names the failed structure instead of zero unreadable items' {
        foreach ($mode in @(2, 3, 6, 10)) {
            $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::Build(0, $mode))
            Assert-True $inv.Damaged; Assert-Equal $inv.Unreadable 0
            $f = @(Get-PstCcFindings $inv $null $null)
            Assert-Equal $f[0].code 'PST_DAMAGED'
            Assert-True (-not $f[0].message.Contains('0 unreadable items'))
            Assert-True ($f[0].message -match 'header|folder tree|B-trees|folder under|top folder')            Assert-True ($f[0].message.Contains('scanpst')); Assert-True ($f[0].message.Contains('copy'))
        }
    }
    Test-Case 'unknown encryption is unsupported before CRC checking and names its hex value' {
        foreach ($crypt in @(3, 5, 255)) {
            $bytes = [PstCcTests010.Fixture]::Build(0, 6)
            $bytes[0x201] = [byte]$crypt
            Assert-Equal ([PstCc010.Reader]::HeaderStatus($bytes)) 'PST_UNSUPPORTED'
            $inv = [PstCc010.Reader]::ScanBytes($bytes)
            Assert-Equal $inv.Error 'PST_UNSUPPORTED'; Assert-True (-not $inv.Damaged)
            Assert-Equal $inv.UnsupportedReason ('unknown encryption method 0x' + $crypt.ToString('X2'))
            $f = @(Get-PstCcFindings $inv $null $null)
            Assert-Equal $f.Count 1; Assert-Equal $f[0].code 'PST_UNSUPPORTED'
            Assert-Equal (Get-PstCcVerdict $f).Exit 2
        }
    }
    Test-Case 'contents and hierarchy failures name every lost structure without unreadable placeholders' {
        foreach ($damage in @(11, 12, 14)) {
            $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::Build(0, $damage))
            Assert-True $inv.Damaged; Assert-Equal $inv.Unreadable 0
            Assert-Equal $inv.Folders.Count 1; Assert-Equal $inv.Folders[0].Unreadable 0
            if ($damage -eq 12) { Assert-Equal $inv.Items 1 } else { Assert-Equal $inv.Items 0 }
            $f = @(Get-PstCcFindings $inv $null $null)
            Assert-True (-not $f[0].message.Contains('unreadable'))
            Assert-True ($f[0].message.Contains('could not be read'))
            Assert-True ($f[0].message.Contains('scanpst'))
            if ($damage -in @(11, 14)) { Assert-True ($f[0].message.Contains('contents of folder (top)')) }
            if ($damage -in @(12, 14)) { Assert-True ($f[0].message.Contains('hierarchy of folder (top)')) }
        }
    }
    Test-Case 'damage findings combine item count and structural reasons and use the singular' {
        $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::Build(0, 13))
        Assert-True $inv.Damaged; Assert-Equal $inv.Unreadable 1
        $f = @(Get-PstCcFindings $inv $null $null)
        Assert-True ($f[0].message.Contains('1 unreadable item;'))
        Assert-True (-not $f[0].message.Contains('1 unreadable items'))
        Assert-True ($f[0].message.Contains('hierarchy of folder (top) could not be read'))
        $inv.Unreadable = 3
        $f = @(Get-PstCcFindings $inv $null $null)
        Assert-True ($f[0].message.Contains('3 unreadable items;'))
        Assert-True ($f[0].message.Contains('hierarchy of folder (top) could not be read'))
    }
    Test-Case 'malformed sender fields are absent and SMTP takes precedence over the legacy address' {
        $expected = @('smtp@example.test', 'Sender <legacy@example.test>', 'Sender', 'Sender <smtp@example.test>', 'Name <legacy@example.test>')
        $cases = @(14, 15, 16, 17, 22)
        for ($i = 0; $i -lt $cases.Count; $i++) {
            $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::Build(0, 0, $cases[$i]))
            Assert-Equal $inv.Items 1; Assert-Equal $inv.Unreadable 0
            Assert-True (-not $inv.Damaged); Assert-True (-not $inv.Limited)
            Assert-Equal $inv.Mail[0].From $expected[$i]
        }
    }
    Test-Case 'oversized display-only sender values are absent without stopping the scan' {
        foreach ($tag in @(0x0c1a, 0x5d01, 0x0c1f)) {
            $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::OversizedSender($tag))
            Assert-Equal $inv.Items 1; Assert-Equal $inv.Unreadable 0
            Assert-True (-not $inv.Damaged); Assert-True (-not $inv.Limited)
            if ($tag -eq 0x0c1a) { Assert-Equal $inv.Mail[0].From 'smtp@example.test' }
            elseif ($tag -eq 0x5d01) { Assert-Equal $inv.Mail[0].From 'Sender <legacy@example.test>' }
            else { Assert-Equal $inv.Mail[0].From 'Sender' }
        }
    }
    Test-Case 'malformed property payloads are absent while the readable message PC still counts' {
        foreach ($propertyCase in @(18, 19, 20, 21)) {
            $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::Build(0, 0, $propertyCase))
            Assert-Equal $inv.Items 1; Assert-Equal $inv.Unreadable 0; Assert-True (-not $inv.Damaged)
            if ($propertyCase -eq 18) { Assert-Equal $inv.Mail[0].Subject '' }
            if ($propertyCase -eq 19) { Assert-Equal $inv.Mail[0].Time $null }
            if ($propertyCase -eq 20) { Assert-Equal $inv.Folders[0].Classes['IPM.Note'] 1 }
            if ($propertyCase -eq 21) { Assert-Equal $inv.Mail[0].Id '' }
        }
    }
    Test-Case 'PT_I8 size is never read and odd-typed properties are absent without unreadable counts' {
        $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::Build(0, 0, 1))
        Assert-Equal $inv.Items 1; Assert-Equal $inv.Unreadable 0; Assert-True (-not $inv.Damaged)
        $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::Build(0, 0, 4))
        Assert-Equal $inv.Items 1; Assert-Equal $inv.MailItems 1; Assert-Equal $inv.Unreadable 0
        Assert-True (-not $inv.Damaged); Assert-Equal $inv.Mail[0].Id ''; Assert-Equal $inv.Mail[0].Subject ''
        Assert-Equal $inv.Mail[0].From ''; Assert-Equal $inv.Mail[0].Time $null
        Assert-Equal $inv.Folders[0].Classes['IPM.Note'] 1
    }
    Test-Case 'zero, negative, out-of-range and post-9000 FILETIMEs mean no date; submit fallback works' {
        foreach ($mode in @(3, 8, 9, 10, 12)) {
            $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::Build(0, 0, $mode))
            Assert-Equal $inv.Items 1; Assert-Equal $inv.Unreadable 0; Assert-True (-not $inv.Damaged)
            Assert-Equal $inv.Mail[0].Time $null; Assert-Equal $inv.Folders[0].Years['unknown'] 1
        }
        $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::Build(0, 0, 2))
        Assert-Equal $inv.Mail[0].Time.Year 2020; Assert-True (-not $inv.Damaged)
    }
    Test-Case 'STRING8 class, subject and id decode with cp1252 or Latin-1 fallback' {
        $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::Build(0, 0, 5))
        Assert-Equal $inv.MailItems 1; Assert-Equal $inv.Mail[0].Id '<a@b>'
        Assert-Equal $inv.Mail[0].Subject ('Caf' + [char]233); Assert-True (-not $inv.Damaged)
        $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::Build(0, 0, 11))
        try { $encoding = [Text.Encoding]::GetEncoding(1252) } catch { $encoding = [Text.Encoding]::GetEncoding(28591) }
        Assert-Equal $inv.Mail[0].Subject ($encoding.GetString([byte[]]@(128)))
    }
    Test-Case 'Outlook subject prefix marker is removed before fallback matching' {
        $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::Build(0, 0, 6))
        Assert-Equal $inv.Mail[0].Subject 'RE: hello'
        $r = Compare-TestMail @($inv.Mail.ToArray()) @((New-TestMail '' 'RE: hello'))
        Assert-Equal $r.InPst 1
    }
    Test-Case 'decoded-byte work budget counts each shared block read and has the exact default' {
        $bytes = [PstCcTests010.Fixture]::Build(0, 0)
        $reader = New-TestReader $bytes
        try {
            Assert-Equal (Get-TestReaderField $reader 'decodedLimit') (16L * $bytes.Length + 256MB)
        } finally { $reader.Dispose() }
        $reader = New-TestReader $bytes
        try {
            $inv = Invoke-TestReader $reader; Assert-True (-not $inv.Damaged)
            $flags = [Reflection.BindingFlags]'Instance,NonPublic'
            $block = [PstCc010.Reader].GetMethod('GetBlock', $flags).Invoke($reader, [object[]]@([uint64]20))
            $read = [PstCc010.Reader].GetMethod('ReadBlock', $flags)
            $before = Get-TestReaderField $reader 'decodedBytes'
            $a = $read.Invoke($reader, [object[]]@($block)); $b = $read.Invoke($reader, [object[]]@($block))
            Assert-Equal (Get-TestReaderField $reader 'decodedBytes') ($before + 2L * $a.Length)
            Set-TestReaderField $reader 'decodedLimit' (Get-TestReaderField $reader 'decodedBytes')
            $caught = $false; try { $read.Invoke($reader, [object[]]@($block)) | Out-Null } catch { $caught = $true }
            Assert-True $caught
            Assert-Equal (Get-TestReaderField $reader 'decodedBytes') ($before + 2L * $a.Length)
        } finally { $reader.Dispose() }
    }
    Test-Case 'work and memory ceilings stop with PST_LIMIT, partial counts, exit 2 and comparison' {
        $bytes = [PstCcTests010.Fixture]::Build(0, 0, 13)
        foreach ($kind in @('work', 'memory', 'items')) {
            $reader = New-TestReader $bytes
            try {
                # Store/folder/tables and the first message fit; the second must stop the scan.
                if ($kind -eq 'work') {
                    $probe = New-TestReader ([PstCcTests010.Fixture]::Build(0, 0))
                    try { Invoke-TestReader $probe | Out-Null; $budget = Get-TestReaderField $probe 'decodedBytes' }
                    finally { $probe.Dispose() }
                    # Leave room for the slightly larger two-row contents table (including alignment).
                    Set-TestReaderField $reader 'decodedLimit' ($budget + 16)
                }
                if ($kind -eq 'memory') { Set-TestReaderField $reader 'retainedLimit' 36 }
                if ($kind -eq 'items') { Set-TestReaderField $reader 'itemLimit' 1 }
                $inv = Invoke-TestReader $reader
                Assert-True $inv.Limited; Assert-True (-not $inv.Damaged); Assert-Equal $inv.Unreadable 0
                if ($kind -ne 'items') { Assert-Equal $inv.Items 1; Assert-Equal $inv.Mail.Count 1 }
                $r = Compare-TestMail @($inv.Mail.ToArray()) @((New-TestMail '<a@b>'))
                $f = @(Get-PstCcFindings $inv $null $r)
                Assert-Equal $f[0].code 'PST_LIMIT'; Assert-True ($f[0].message.Contains('incomplete'))
                Assert-Equal (Get-PstCcVerdict $f).Exit 2
            } finally { $reader.Dispose() }
        }
    }
    Test-Case 'text counts have thousands separators and sizes choose B, KB, MB and GB' {
        Assert-Equal (Format-PstCcNumber 1234567) '1,234,567'
        Assert-Equal (Format-PstCcSize 0) '0.0 B'; Assert-Equal (Format-PstCcSize 999) '999.0 B'
        Assert-Equal (Format-PstCcSize 1024) '1.0 KB'; Assert-Equal (Format-PstCcSize 1536) '1.5 KB'
        Assert-Equal (Format-PstCcSize 1MB) '1.0 MB'; Assert-Equal (Format-PstCcSize 2GB) '2.0 GB'
        $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::Build(0, 0))
        $p = ConvertTo-PstCcInventory $inv 'tiny.pst'; $p.items = 12345
        $b = [ordered]@{ account = $null; snapshot_utc = ''; folders = @(); missing_sample = @()
            in_pst = 1234; missing = 2345; after_export = 3456; only_in_pst = 4567 }
        $lines = @(Format-PstCcReport @{ pst = $p; mailbox = $b; findings = @(); verdict = 'missing' })
        Assert-True ($lines[1].Contains('12.0 KB')); Assert-True ($lines[1].Contains('12,345 items'))
        Assert-True (($lines -join "`n").Contains('In PST: 1,234 / missing: 2,345 / arrived after export: 3,456 / only in PST: 4,567'))
    }
    Test-Case 'C# permute known vector and cyclic involution over full byte range' {
        Assert-Equal (([PstCc010.Reader]::Decode([byte[]]@(65, 54, 19, 98, 168, 33), 1, 0)) -join ',') '0,1,2,3,4,5'
        $bytes = [byte[]](0..255)
        $encoded = [PstCc010.Reader]::Decode($bytes, 2, [uint32]305419896)
        Assert-True (($encoded -join ',') -ne ($bytes -join ','))
        Assert-Equal (([PstCc010.Reader]::Decode($encoded, 2, [uint32]305419896)) -join ',') ($bytes -join ',')
    }
    foreach ($encoding in @(0, 1, 2)) {
        Test-Case ('C# complete byte-array inventory encoding ' + $encoding) {
            $r = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::Build($encoding, 0))
            Assert-Equal $r.Error ''; Assert-True (-not $r.Damaged)
            Assert-Equal $r.Items 1; Assert-Equal $r.MailItems 1; Assert-Equal $r.Folders.Count 1
            Assert-Equal $r.Folders[0].Path '(top)'; Assert-Equal $r.DisplayName 'Tiny'
            Assert-Equal $r.Mail[0].Subject 'Test mail'
            Assert-Equal $r.Mail[0].Time.ToUniversalTime().Year 2020
        }
    }
    foreach ($damage in 1..10) {
        Test-Case ('C# damaged block, structure or cycle ' + $damage) {
            $r = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::Build(0, $damage))
            Assert-True $r.Damaged
            if ($damage -in @(1, 4, 5)) { Assert-Equal $r.Unreadable 1; Assert-Equal $r.Items 0 }
        }
    }
    Test-Case 'C# mail-class prefixes' {
        foreach ($cls in @('', 'IPM.Note.Custom', 'ipm.schedule.meeting.request', 'IPM.Post', 'REPORT.IPM.Note.NDR')) { Assert-True ([PstCc010.Reader]::IsMail($cls)) }
        foreach ($cls in @('IPM.Appointment', 'IPM.Contact', 'IPM.Task', 'IPM.StickyNote')) { Assert-True (-not [PstCc010.Reader]::IsMail($cls)) }
    }
    Test-Case 'JSON projection hides ids; years sorted and date includes offset' {
        $inv = [PstCc010.Reader]::ScanBytes([PstCcTests010.Fixture]::Build(0, 0))
        $p = ConvertTo-PstCcInventory $inv $pstPath
        $json = ConvertTo-Json -InputObject $p -Depth 32
        Assert-True (-not $json.Contains('<a@b>')); Assert-True (-not $json.Contains('Time'))
        Assert-True ($p.oldest_mail -match 'T\d\d:\d\d:\d\d[+-]\d\d:\d\d$')
        $map = ConvertTo-PstCcYearMap @{ unknown = 1; '2020' = 1; '1999' = 1 }
        Assert-Equal (@($map.Keys) -join ',') '1999,2020,unknown'
        $report = [ordered]@{ pst = $p; mailbox = $null; findings = @(New-PstCcFinding 'PST_SUMMARY' 'info' 'one item'); verdict = 'ok' }
        $lines = @(Format-PstCcReport $report)
        Assert-Equal $lines[-1] 'Verdict: ok'
        foreach ($line in $lines) { Assert-True ($line.Length -le 120) }
    }
    Test-Case 'main writes only report JSON to the success stream; usage is one fixed stderr line' {
        $savedOut = [Console]::Out; $savedErr = [Console]::Error
        $out = New-Object IO.StringWriter; $err = New-Object IO.StringWriter
        try {
            [Console]::SetOut($out); [Console]::SetError($err)
            $code = -1
            $output = @(Invoke-PstCcMain @('-Pst', $pstPath, '-Json') ([ref]$code))
            Assert-Equal $code 0
            Assert-Equal $output.Count 1; Assert-Equal $out.ToString() ''
            $j = ConvertFrom-Json -InputObject $output[0]
            Assert-Equal $j.tool 'PstCoverageCheck'; Assert-Equal $j.pst.items 1; Assert-Equal $err.ToString() ''
            [void]$out.GetStringBuilder().Clear()
            $output = @(Invoke-PstCcMain @('-Pst', $pstPath, '-Json', '-Json') ([ref]$code))
            Assert-Equal $code 3; Assert-Equal $output.Count 0; Assert-Equal $out.ToString() ''
            Assert-True ($err.ToString() -match '^Error: [^\r\n]+\r?\n$')
        } finally { [Console]::SetOut($savedOut); [Console]::SetError($savedErr) }
    }
    Test-Case 'in-session script capture, JSON piping, redirection and text output preserve Unicode and process settings' {
        $unicodePath = Join-Path $scratch 'unicode.pst'
        [IO.File]::WriteAllBytes($unicodePath, [PstCcTests010.Fixture]::Build(0, 0, 23))
        $name = ([string][char]0x05d3) + [char]0x05d5 + [char]0x05d0 + [char]0x05e8 + ' ' + [char]::ConvertFromUtf32(0x1f600)
        $encoding = [Console]::OutputEncoding; $protocol = [Net.ServicePointManager]::SecurityProtocol
        try {
            [Console]::OutputEncoding = [Text.Encoding]::ASCII
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::SystemDefault
            $x = & $tool -Pst $unicodePath -Json
            Assert-Equal $LASTEXITCODE 0; Assert-True ($x -is [string])
            $j = ConvertFrom-Json -InputObject $x
            Assert-Equal $j.tool 'PstCoverageCheck'; Assert-Equal $j.pst.items 1
            Assert-Equal $j.pst.folders[0].path $name
            $j = & $tool -Pst $unicodePath -Json | ConvertFrom-Json
            Assert-Equal $j.pst.folders[0].path $name
            $redirected = Join-Path $scratch 'out.json'
            & $tool -Pst $unicodePath -Json > $redirected
            $j = Get-Content -LiteralPath $redirected -Raw | ConvertFrom-Json
            Assert-Equal $j.pst.folders[0].path $name
            $text = @(& $tool -Pst $unicodePath)
            Assert-Equal $text[-1] 'Verdict: ok'; Assert-True (($text -join "`n").Contains($name))
            Assert-Equal ([Console]::OutputEncoding.CodePage) ([Text.Encoding]::ASCII.CodePage)
            Assert-Equal ([Net.ServicePointManager]::SecurityProtocol) ([Net.SecurityProtocolType]::SystemDefault)
            $savedErr = [Console]::Error; $err = New-Object IO.StringWriter
            try {
                [Console]::SetError($err)
                $output = @(& $tool -Pst $unicodePath -Json -Json)
                Assert-Equal $LASTEXITCODE 3; Assert-Equal $output.Count 0
                Assert-True ($err.ToString() -match '^Error: [^\r\n]+\r?\n$')
            } finally { [Console]::SetError($savedErr); $err.Dispose() }
            Assert-Equal ([Console]::OutputEncoding.CodePage) ([Text.Encoding]::ASCII.CodePage)
            Assert-Equal ([Net.ServicePointManager]::SecurityProtocol) ([Net.SecurityProtocolType]::SystemDefault)
        } finally {
            [Net.ServicePointManager]::SecurityProtocol = $protocol
            [Console]::OutputEncoding = $encoding
        }
    }
} finally {
    $env:PSTCC_GRAPH_BASE = $oldBase; $env:PSTCC_TEST_TOKEN = $oldToken
    # Delete only this test's verified, unique directory underneath tests/.
    $resolvedScratch = [IO.Path]::GetFullPath($scratch)
    $allowedParent = [IO.Path]::GetFullPath($PSScriptRoot).TrimEnd('\') + '\'
    if ($resolvedScratch.StartsWith($allowedParent, [StringComparison]::OrdinalIgnoreCase) -and
        [IO.Path]::GetFileName($resolvedScratch).StartsWith('.tmp-')) {
        Remove-Item -LiteralPath $resolvedScratch -Recurse -Force
    }
}
[Console]::WriteLine($script:passed.ToString() + '/' + $script:total + ' passed')
if ($script:passed -ne $script:total) { exit 1 }
exit 0
