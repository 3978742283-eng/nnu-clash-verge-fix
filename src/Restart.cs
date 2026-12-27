// Windows Restart Manager, limited to one verified desktop Clash process.
// No file registrations, other processes, services, or forced shutdown flags.
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

namespace NnuInstall {
    public sealed class ClashRestart : IDisposable {
        [StructLayout(LayoutKind.Sequential)]
        struct Target {
            public int Pid;
            public uint TimeLow, TimeHigh;
            public bool Matches(Target other) {
                return Pid==other.Pid && TimeLow==other.TimeLow && TimeHigh==other.TimeHigh;
            }
        }
        [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
        struct Entry {
            public Target Process;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst=256)] public string App;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst=64)] public string Service;
            public int Type;
            public uint Status, Session;
            [MarshalAs(UnmanagedType.Bool)] public bool Restartable;
        }
        [DllImport("rstrtmgr.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
        static extern int RmStartSession(out uint handle, uint flags, StringBuilder key);
        [DllImport("rstrtmgr.dll")]
        static extern int RmRegisterResources(uint handle,uint files,IntPtr fileList,
            uint count,[In] Target[] apps,uint services,IntPtr serviceList);
        [DllImport("rstrtmgr.dll")]
        static extern int RmGetList(uint handle,out uint need,ref uint count,[Out] Entry[] entries,out uint reboot);
        [DllImport("rstrtmgr.dll")]
        static extern int RmShutdown(uint handle,uint flags,IntPtr callback);
        [DllImport("rstrtmgr.dll")]
        static extern int RmRestart(uint handle,uint flags,IntPtr callback);
        [DllImport("rstrtmgr.dll")]
        static extern int RmEndSession(uint handle);

        readonly Target target;
        readonly int session;
        readonly string executable;
        uint handle;
        bool active,requested,resumed;
        public ClashRestart(int pid,long fileTime,string path) {
            using(var self=Process.GetCurrentProcess()) session=self.SessionId;
            executable=path;
            target=new Target {Pid=pid,TimeLow=(uint)fileTime,TimeHigh=(uint)(fileTime>>32)};
        }
        bool StillSameProcess() {
            using (var p=Process.GetProcessById(target.Pid)) {
                long start=p.StartTime.ToUniversalTime().ToFileTimeUtc();
                return p.SessionId==session && session>0 &&
                    p.ProcessName.Equals("clash-verge",StringComparison.OrdinalIgnoreCase) &&
                    p.MainModule.FileName.Equals(executable,StringComparison.OrdinalIgnoreCase) &&
                    (uint)start==target.TimeLow && (uint)(start>>32)==target.TimeHigh;
            }
        }
        public bool Prepare() {
            if (active || !StillSameProcess()) return false;
            if (RmStartSession(out handle,0,new StringBuilder(33))!=0) return false;
            active=true;
            if (RmRegisterResources(handle,0,IntPtr.Zero,1,new[]{target},0,IntPtr.Zero)!=0) return false;
            return OnlyClash();
        }
        bool OnlyClash() {
            uint count=1,need,reboot;
            var entries=new Entry[1];
            if (RmGetList(handle,out need,ref count,entries,out reboot)!=0 ||
                count!=1 || need>1 || reboot!=0) return false;
            Entry item=entries[0];
            return item.Process.Matches(target) && item.Session==session &&
                (item.Type==1 || item.Type==2) && String.IsNullOrEmpty(item.Service);
        }
        public bool RequestExit() {
            if (!active || requested || !OnlyClash() || !StillSameProcess()) return false;
            requested=true;
            // Zero flags allows an application to decline. Never pass RmForceShutdown.
            return RmShutdown(handle,0,IntPtr.Zero)==0;
        }
        public void Resume() {
            if (active && requested && !resumed) {
                resumed=true;
                RmRestart(handle,0,IntPtr.Zero);
            }
        }
        public void Dispose() {
            if (active) { RmEndSession(handle); active=false; }
        }
    }
}
