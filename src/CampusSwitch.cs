// Windows x64, .NET Framework 4. No HTTP listener. The only request is to Clash's own loopback PAC.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

namespace NnuClash {
    public sealed class ProxyState {
        public readonly int Flags;
        public readonly string Url;
        public ProxyState(int flags, string url) { Flags=flags; Url=url ?? ""; }
        public bool Same(ProxyState other) {return other!=null && Flags==other.Flags && Url==other.Url;}
        // WinINet can retain a disabled Clash PAC URL after the registry value disappears.
        // Never replace an unrelated script, even when it is not currently selected.
        public bool Empty {get {
            return (Flags==1 || Flags==9) && (Url.Length==0 ||
                Regex.IsMatch(Url,@"^http://127\.0\.0\.1:[1-9][0-9]{0,4}/commands/pac\z"));
        }}
    }

    // Matches wininet.h for a 64-bit process. Only the flags and PAC URL are updated.
    public static class InternetOptions {
        [StructLayout(LayoutKind.Sequential)]
        struct Options {public int Size; public IntPtr Connection; public int Count, Error; public IntPtr Buffer;}
        [DllImport("wininet.dll", EntryPoint="InternetQueryOptionW", SetLastError=true)]
        static extern bool Query(IntPtr h, int option, ref Options info, ref int size);
        [DllImport("wininet.dll", EntryPoint="InternetSetOptionW", SetLastError=true)]
        static extern bool Set(IntPtr h, int option, ref Options info, int size);
        [DllImport("wininet.dll", EntryPoint="InternetSetOptionW", SetLastError=true)]
        static extern bool Notify(IntPtr h, int option, IntPtr info, int size);
        [DllImport("kernel32.dll")] static extern IntPtr GlobalFree(IntPtr block);

        static Options Make(int flagsKey) {
            if (IntPtr.Size!=8) throw new PlatformNotSupportedException();
            Options o=new Options {Size=Marshal.SizeOf(typeof(Options)), Count=2, Buffer=Marshal.AllocHGlobal(32)};
            for (int i=0;i<32;i+=8) Marshal.WriteInt64(o.Buffer,i,0);
            Marshal.WriteInt32(o.Buffer,0,flagsKey);
            Marshal.WriteInt32(o.Buffer,16,4); // INTERNET_PER_CONN_AUTOCONFIG_URL
            return o;
        }
        static ProxyState Read(int flagsKey) {
            Options o=Make(flagsKey);
            try {
                int size=o.Size;
                if (!Query(IntPtr.Zero,75,ref o,ref size)) throw new Win32Exception(Marshal.GetLastWin32Error());
                return new ProxyState(Marshal.ReadInt32(o.Buffer,8), Marshal.PtrToStringUni(Marshal.ReadIntPtr(o.Buffer,24)));
            } finally {
                IntPtr result=Marshal.ReadIntPtr(o.Buffer,24);
                if (result!=IntPtr.Zero) GlobalFree(result);
                Marshal.FreeHGlobal(o.Buffer);
            }
        }
        public static ProxyState Current() {
            try {return Read(10);} catch(Win32Exception) {return Read(1);}
        }
        internal static bool Change(ProxyState before,ProxyState after) {
            if (!Current().Same(before)) return false;
            Options o=Make(1);
            IntPtr url=Marshal.StringToHGlobalUni(after.Url);
            try {
                Marshal.WriteInt32(o.Buffer,8,after.Flags);
                Marshal.WriteIntPtr(o.Buffer,24,url);
                if (!Set(IntPtr.Zero,75,ref o,o.Size)) throw new Win32Exception(Marshal.GetLastWin32Error());
                Notify(IntPtr.Zero,39,IntPtr.Zero,0);
                Notify(IntPtr.Zero,37,IntPtr.Zero,0);
                var actual=Current();
                return actual.Same(after) || (after.Empty && actual.Empty && actual.Flags==after.Flags);
            } finally {
                Marshal.FreeHGlobal(url);
                Marshal.FreeHGlobal(o.Buffer);
            }
        }
    }

    public static class SwitchRules {
        public static bool IsCampusAdapter(string description) {
            return Regex.IsMatch(description??"", @"^Sangfor SSL VPN.*VNIC( #\d+)?$",RegexOptions.IgnoreCase|RegexOptions.CultureInvariant);
        }
        public static bool ValidV4(IPAddress ip) {
            if (ip.AddressFamily!=AddressFamily.InterNetwork) return false;
            byte[] b=ip.GetAddressBytes();
            return b[0]>0 && b[0]<224 && b[0]!=127 && !(b[0]==169 && b[1]==254);
        }
        public static bool Connected(bool up,bool address,int adapter,int first,int second) {
            return up && address && adapter>0 && (adapter==first || adapter==second);
        }
        public static string PacUrl(int port) {
            if (port<1 || port>65535) throw new ArgumentOutOfRangeException("port");
            return "http://127.0.0.1:"+port+"/commands/pac";
        }
        public static string Plan(ProxyState current, int ownedPort, int wantedPort) {
            if (ownedPort>0 && current.Url==PacUrl(ownedPort) && (current.Flags==5 || current.Flags==13))
                return ownedPort==wantedPort ? "Campus" : "Detach";
            if (!current.Empty) return "Conflict";
            return wantedPort>0 ? "Attach" : "Original";
        }
        public static int VerifiedPort(string body, string expected) {
            string script=body.Replace("\r","").TrimEnd();
            var matches=Regex.Matches(script,@"PROXY 127\.0\.0\.1:(\d{1,5})""");
            if (matches.Count!=1 || !script.StartsWith("// NNU-Clash PAC v1.",StringComparison.Ordinal)) return 0;
            int port=int.Parse(matches[0].Groups[1].Value);
            if (port<1 || port>65535) return 0;
            string canonical=script.Replace("PROXY 127.0.0.1:"+port+"\"","PROXY 127.0.0.1:%mixed-port%\"");
            using(var sha=SHA256.Create()) {
                string hash=BitConverter.ToString(sha.ComputeHash(Encoding.UTF8.GetBytes(canonical))).Replace("-","");
                return hash==expected ? port : 0;
            }
        }
    }

    public static class NetworkProbe {
        [DllImport("iphlpapi.dll")] static extern uint GetBestInterface(uint destination, out uint index);
        [DllImport("iphlpapi.dll")] static extern uint GetExtendedTcpTable(IntPtr buf,ref int len,bool order,int af,int cls,uint reserved);
        public static int Best(string ip) {
            uint index;
            return GetBestInterface(BitConverter.ToUInt32(IPAddress.Parse(ip).GetAddressBytes(),0),out index)==0 ? (int)index : -1;
        }
        // Local route lookups only. No packets sent to the library or to an internet check server.
        public static bool CampusOnline() {
            foreach(NetworkInterface n in NetworkInterface.GetAllNetworkInterfaces()) {
                if (!SwitchRules.IsCampusAdapter(n.Description) || n.OperationalStatus!=OperationalStatus.Up ||
                    !n.Supports(NetworkInterfaceComponent.IPv4)) continue;
                var p=n.GetIPProperties();
                int index=p.GetIPv4Properties().Index;
                bool ipv4=false;
                foreach(var a in p.UnicastAddresses)
                    if (SwitchRules.ValidV4(a.Address) && a.DuplicateAddressDetectionState==DuplicateAddressDetectionState.Preferred) ipv4=true;
                if (SwitchRules.Connected(true,ipv4,index,Best("202.119.108.140"),Best("202.119.108.15"))) return true;
            }
            return false;
        }
        public static bool MetaReady() {
            foreach(var n in NetworkInterface.GetAllNetworkInterfaces()) {
                if (n.Description!="Meta Tunnel" || n.OperationalStatus!=OperationalStatus.Up || !n.Supports(NetworkInterfaceComponent.IPv4)) continue;
                var p=n.GetIPProperties();
                if (p.GetIPv4Properties().Index!=Best("198.18.0.2")) continue;
                foreach(var a in p.UnicastAddresses) if (a.Address.ToString()=="198.18.0.1") return true;
            }
            return false;
        }
        public static int DesktopClash() {
            int found=0,session;
            using(Process self=Process.GetCurrentProcess()) session=self.SessionId;
            foreach(Process p in Process.GetProcessesByName("clash-verge")) {
                using (p) {
                    if (p.SessionId!=session) continue;
                    if (found!=0) return 0;
                    found=p.Id;
                }
            }
            return found;
        }
        struct Listener {public int Port,Pid;public bool V4Loopback;}
        static List<Listener> Listeners() {
            var results=new List<Listener>();
            foreach(int af in new[]{2,23}) {
                int size=0;
                GetExtendedTcpTable(IntPtr.Zero,ref size,false,af,3,0);
                if (size<4 || size>16777216) continue;
                IntPtr buf=Marshal.AllocHGlobal(size);
                try {
                    if (GetExtendedTcpTable(buf,ref size,false,af,3,0)!=0) continue;
                    int count=Marshal.ReadInt32(buf),stride=af==2?24:56;
                    if(count<0 || count>(size-4)/stride) continue;
                    for(int i=0;i<count;i++) {
                        int pos=4+i*stride, po=pos+(af==2?8:20);
                        int port=(Marshal.ReadByte(buf,po)<<8)+Marshal.ReadByte(buf,po+1);
                        bool loop=af==2 && Marshal.ReadInt32(buf,pos+4)==0x0100007F;
                        results.Add(new Listener {Port=port,Pid=Marshal.ReadInt32(buf,pos+stride-4),V4Loopback=loop});
                    }
                } finally {Marshal.FreeHGlobal(buf);}
            }
            return results;
        }
        static string ReadLocal(int port) {
            var req=(HttpWebRequest)WebRequest.Create(SwitchRules.PacUrl(port));
            req.Proxy=null; req.AllowAutoRedirect=false; req.KeepAlive=false;
            req.Timeout=1500; req.ReadWriteTimeout=1500; req.MaximumResponseHeadersLength=16;
            using(var res=(HttpWebResponse)req.GetResponse()) {
                if (res.StatusCode!=HttpStatusCode.OK || res.ContentLength>131072 ||
                    !res.ContentType.StartsWith("application/x-ns-proxy-autoconfig", StringComparison.OrdinalIgnoreCase)) return "";
                using(var input=res.GetResponseStream()) using(var output=new MemoryStream()) {
                    byte[] buf=new byte[4096];
                    for(int n;(n=input.Read(buf,0,buf.Length))!=0;) {
                        if (output.Length+n>131072) return "";
                        output.Write(buf,0,n);
                    }
                    return new UTF8Encoding(false,true).GetString(output.ToArray());
                }
            }
        }
        public static int PacPort(int appPid,string expected) {
            if (appPid<=0 || appPid!=DesktopClash() || !MetaReady()) return 0;
            var table=Listeners();
            foreach (var t in table) {
                if(t.Pid!=appPid || !t.V4Loopback) continue;
                try {
                    int mixed=SwitchRules.VerifiedPort(ReadLocal(t.Port),expected);
                    if(mixed<=0) continue;
                    foreach(var p in table) if(p.Port==mixed) {
                        using(var core=Process.GetProcessById(p.Pid))
                            if(core.ProcessName.Equals("verge-mihomo",StringComparison.OrdinalIgnoreCase)) return t.Port;
                    }
                } catch(WebException) {} catch(IOException) {} catch(ArgumentException) {}
            }
            return 0;
        }
    }

    internal sealed class DesktopSwitch {
        static readonly string Root=AppDomain.CurrentDomain.BaseDirectory;
        static readonly string OwnerFile=Path.Combine(Root,"active-port.txt");
        static readonly string StateFile=Path.Combine(Root,"state.txt");
        const string Instance=@"Local\NNU-Clash-Switch-v1";
        readonly AutoResetEvent changed=new AutoResetEvent(false);
        readonly int pid;
        readonly string hash;
        string status="";
        int owned;
        public DesktopSwitch(int clash, string digest) {pid=clash;hash=digest;owned=ReadOwner();}
        static int ReadOwner() {
            if (!File.Exists(OwnerFile)) return 0;
            var info=new FileInfo(OwnerFile);
            if ((info.Attributes & FileAttributes.ReparsePoint)!=0 || info.Length>16) throw new IOException();
            int port;
            if (!int.TryParse(File.ReadAllText(OwnerFile),out port) || port<1 || port>65535) throw new IOException();
            return port;
        }
        static void WriteLocal(string path,string value) {
            if (File.Exists(path) && (File.GetAttributes(path)&FileAttributes.ReparsePoint)!=0) throw new IOException();
            string tmp=path+"."+Guid.NewGuid().ToString("N")+".tmp";
            try {
                File.WriteAllText(tmp,value,Encoding.ASCII);
                if (File.Exists(path)) File.Replace(tmp,path,null);
                else File.Move(tmp,path);
            } finally { if(File.Exists(tmp)) File.Delete(tmp); }
        }
        void ForgetOwner() {
            if (owned>0 && ReadOwner()==owned) File.Delete(OwnerFile);
            owned=0;
        }
        void Report(string result) {
            if (result==status) return;
            try {
                WriteLocal(StateFile,pid+" "+result+" "+DateTime.UtcNow.ToString("yyyyMMddTHHmmssZ"));
                status=result;
            } catch (IOException) {} catch (UnauthorizedAccessException) {}
        }
        string Reconcile(int wanted) {
            if (owned==0 && wanted==0) return "Original";
            var now=InternetOptions.Current();
            string plan=SwitchRules.Plan(now,owned,wanted);
            if (plan=="Campus") return plan;
            if (plan=="Detach") {
                var empty=new ProxyState(now.Flags & ~4,"");
                if (!InternetOptions.Change(now,empty)) return "Retry";
                ForgetOwner();
                if (wanted==0) return "Original";
                now=InternetOptions.Current();
                plan=SwitchRules.Plan(now,0,wanted);
            }
            if (owned!=0) ForgetOwner(); // a different owner took over; never clear their proxy
            if (plan!="Attach") return plan;
            if (!NetworkProbe.CampusOnline() || NetworkProbe.DesktopClash()!=pid) return "Retry";
            WriteLocal(OwnerFile,wanted.ToString());
            owned=wanted;
            return InternetOptions.Change(now,new ProxyState(now.Flags | 4,SwitchRules.PacUrl(wanted))) ? "Campus" : "Retry";
        }
        void Loop() {
            NetworkAddressChangedEventHandler signal=delegate {changed.Set();};
            NetworkChange.NetworkAddressChanged+=signal;
            using(var stop=new EventWaitHandle(false,EventResetMode.ManualReset,Instance+"-Stop")) {
                try {
                    var signals=new WaitHandle[]{stop,changed};
                    while(NetworkProbe.DesktopClash()==pid) {
                        int interval=3000;
                        try {
                            bool online=NetworkProbe.CampusOnline();
                            int target=online ? NetworkProbe.PacPort(pid,hash) : 0;
                            string result=Reconcile(target);
                            if (online && target==0 && result=="Original") result="WaitingForClash";
                            if(result=="Retry" || result=="WaitingForClash") interval=1200;
                            Report(result);
                        } catch (Exception) {
                            try {Reconcile(0);} catch (Exception) {}
                            Report("CheckFailed");
                        }
                        if(WaitHandle.WaitAny(signals,interval)==0) break;
                    }
                } finally {
                    NetworkChange.NetworkAddressChanged-=signal;
                    bool clean=false;
                    for(int i=0;i<3 && !clean;i++) {
                        try {clean=Reconcile(0)!="Retry";} catch(Exception) {}
                        if(!clean) Thread.Sleep(150);
                    }
                    Report(clean?"Stopped":"CheckFailed");
                }
            }
        }
        public static int Main(string[] args) {
            if (args.Length!=2 || args[0]!="--follow-clash" || !Regex.IsMatch(args[1],@"^[0-9A-F]{64}$")) return 2;
            try {
                using (var single=new Mutex(false,Instance)) {
                    bool mine;
                    try { mine=single.WaitOne(6000); } catch(AbandonedMutexException) {mine=true;}
                    if (!mine) return 3;
                    try {
                        int cv=NetworkProbe.DesktopClash();
                        if (cv<=0) return 4;
                        new DesktopSwitch(cv,args[1]).Loop();
                        return 0;
                    } finally {single.ReleaseMutex();}
                }
            } catch(Exception) {return 5;}
        }
    }
}
