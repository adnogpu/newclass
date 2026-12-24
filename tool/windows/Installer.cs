using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

internal static class Installer
{
    const string App = "newclass.exe";
    const string Remove = "Uninstall.exe";
    const string Manifest = ".newclass-install";
    const string Portable = ".newclass-portable";
    const int MaxPortableBytes = 65536;
    const string Key = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\NewClass";
    const string Desktop = "@Desktop";
    const string StartMenu = "@StartMenu";
    static readonly StringComparer Names = StringComparer.OrdinalIgnoreCase;
    static readonly UTF8Encoding Utf8 = new UTF8Encoding(false, true);
    static readonly string Self = Assembly.GetExecutingAssembly().Location;
    static readonly Regex Device = new Regex(@"^(CON|PRN|AUX|NUL|CLOCK\$|CONIN\$|CONOUT\$|COM[0-9¹²³]|LPT[0-9¹²³]) *(\.|$)|~[0-9]", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

    [STAThread]
    static int Main(string[] args)
    {
        bool quiet = args.Length != 0;
        try
        {
#if !UNINSTALLER
            if (args.SequenceEqual(new[] { "--verify" })) { ReadPayload(null); return 0; }
            if (args.SequenceEqual(new[] { "--test-rollback" })) { TestRollback(); return 0; }
#endif
            using (Mutex gate = new Mutex(false, @"Local\com.adnogpu.NewClass.Setup"))
            {
                try { if (!gate.WaitOne(0)) throw new IOException("另一个安装或更新任务正在运行。"); }
                catch (AbandonedMutexException) { }
                try
                {
#if UNINSTALLER
                    if (args.Length != 0 && !args.SequenceEqual(new[] { "--uninstall" })) return 2;
                    quiet = false;
                    Application.EnableVisualStyles();
                    Uninstall();
#else
                    if (args.Length == 0)
                    {
                        Application.EnableVisualStyles();
                        Application.SetCompatibleTextRenderingDefault(false);
                        using (SetupForm form = new SetupForm()) { Application.Run(form); return form.Result; }
                    }
                    int pid;
                    if (args.Length != 5 || args[0] != "--update" || args[1] != "--target" ||
                        args[3] != "--wait-pid" || !Int32.TryParse(args[4], out pid) || pid <= 0) return 2;
                    // Dart launches detached and exits, so it cannot display a later failure.
                    quiet = !Environment.UserInteractive || HasErrorStream();
                    string root = Root(args[2]);
                    WaitForExit(pid);
                    Deploy(root, true, false);
#endif
                    return 0;
                }
                finally { gate.ReleaseMutex(); }
            }
        }
        catch (Exception e)
        {
            if (quiet) Console.Error.WriteLine(e.Message);
            else MessageBox.Show(e.Message, "NewClass", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    [DllImport("kernel32.dll")]
    static extern IntPtr GetStdHandle(int standardHandle);

    static bool HasErrorStream()
    {
        IntPtr stream = GetStdHandle(-12);
        return stream != IntPtr.Zero && stream != new IntPtr(-1);
    }

    static void WaitForExit(int pid)
    {
        if (pid == Process.GetCurrentProcess().Id) throw new IOException("等待的进程编号无效。");
        try
        {
            using (Process process = Process.GetProcessById(pid))
                if (!process.WaitForExit(120000)) throw new IOException("等待 NewClass 退出超时。");
        }
        catch (ArgumentException) { } // The caller may already have exited.
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern uint GetFileAttributes(string path);

    // File.Exists hides access errors and cannot distinguish dangling junctions.
    static bool Exists(string path, bool directory)
    {
        uint flags = GetFileAttributes(path);
        if (flags == UInt32.MaxValue)
        {
            int error = Marshal.GetLastWin32Error();
            if (error == 2 || error == 3) return false;
            throw new Win32Exception(error, "无法访问路径 " + path);
        }
        if ((flags & (uint)FileAttributes.ReparsePoint) != 0 || ((flags & 16) != 0) != directory)
            throw new IOException("路径包含链接或文件类型冲突 " + path);
        return true;
    }

    static string Relative(string name)
    {
        string path = name.Replace('/', '\\');
        foreach (string part in path.Split('\\'))
            if (part.Length == 0 || part.Length > 255 || part.EndsWith(".", StringComparison.Ordinal) ||
                part.EndsWith(" ", StringComparison.Ordinal) || part.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0 || Device.IsMatch(part))
                throw new InvalidDataException("文件名不安全 " + name);
        return path;
    }

    static string Root(string path)
    {
        path = path.Replace('/', '\\').TrimEnd('\\');
        if (!Regex.IsMatch(path, @"^[a-zA-Z]:\\.") || !Names.Equals(path, Path.GetFullPath(path)) ||
            (new DriveInfo(path.Substring(0, 3)).DriveType != DriveType.Fixed &&
             new DriveInfo(path.Substring(0, 3)).DriveType != DriveType.Removable))
            throw new IOException("请选择本地磁盘上的独立文件夹。");
        Relative(path.Substring(3));
        Check(path, true);
        return path;
    }

    static bool Check(string path, bool directory)
    {
        string parent = Path.GetDirectoryName(path);
        if (!String.IsNullOrEmpty(parent) && parent.Length > 3 && !Check(parent, true)) return false;
        return Exists(path, directory);
    }

    static string Inside(string root, string relative)
    {
        string path = Path.GetFullPath(Path.Combine(root, Relative(relative)));
        if (!path.StartsWith(root + "\\", StringComparison.OrdinalIgnoreCase)) throw new IOException("文件超出安装目录。");
        return path;
    }

    static string Digest(Stream input)
    {
        using (SHA256 sha = SHA256.Create()) return BitConverter.ToString(sha.ComputeHash(input)).Replace("-", "");
    }

    static string Digest(string path)
    {
        if (!Check(path, false)) throw new FileNotFoundException("缺少文件 " + path);
        using (Stream file = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.Read)) return Digest(file);
    }

    static Stream Resource(string name)
    {
        Stream stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("NewClass." + name);
        if (stream == null || stream.Length == 0) throw new InvalidDataException("缺少安装资源 " + name);
        return stream;
    }

    static void Copy(Stream source, Stream output, long length)
    {
        byte[] buffer = new byte[81920];
        int read;
        while ((read = source.Read(buffer, 0, buffer.Length)) != 0)
        {
            length -= read;
            if (length < 0) throw new InvalidDataException("解压后文件过大。");
            output.Write(buffer, 0, read);
        }
        if (length != 0) throw new InvalidDataException("安装资源不完整。");
    }

    // A null destination validates every entry, without creating even a temporary directory.
    static Dictionary<string, string> ReadPayload(string stage, bool portable = false)
    {
        var files = Inventory();
        byte[] manifest = null;
        var entries = new HashSet<string>(Names);
        var dirs = new HashSet<string>(Names);
        var leaves = new HashSet<string>(Names);
        using (Stream stream = Resource("Payload"))
        {
            if (Digest(stream) != BuildInfo.Hash) throw new InvalidDataException("安装包校验失败，请重新下载。");
            stream.Position = 0;
            using (var archive = new ZipArchive(stream, ZipArchiveMode.Read, false, Utf8))
            {
                long remaining = 2147483648L;
                foreach (ZipArchiveEntry entry in archive.Entries)
                {
                    string raw = entry.FullName.Replace('/', '\\');
                    bool directory = raw.EndsWith("\\", StringComparison.Ordinal);
                    string name = Relative(directory ? raw.Substring(0, raw.Length - 1) : raw);
                    int flags = entry.ExternalAttributes;
                    int type = (flags >> 16) & 0xf000;
                    if ((flags & 0x400) != 0 || (type != 0 && type != (directory ? 0x4000 : 0x8000)) ||
                        !entries.Add(name) || leaves.Contains(name) || (!directory && dirs.Contains(name)) ||
                        Names.Equals(name.Split('\\')[0], Manifest) || Names.Equals(name.Split('\\')[0], Remove) ||
                        name.StartsWith("@", StringComparison.Ordinal) ||
                        (name.StartsWith(".newclass-", StringComparison.OrdinalIgnoreCase) && (directory || name != Portable)))
                        throw new InvalidDataException("安装资源含有链接、重名或保留路径 " + name);
                    for (string parent = Path.GetDirectoryName(name); !String.IsNullOrEmpty(parent); parent = Path.GetDirectoryName(parent))
                    {
                        if (leaves.Contains(parent)) throw new InvalidDataException("安装资源路径冲突 " + parent);
                        dirs.Add(parent);
                    }
                    if (directory)
                    {
                        if (entry.Length != 0) throw new InvalidDataException("目录条目异常。");
                        dirs.Add(name);
                        continue;
                    }
                    if (entry.Length < 0 || entry.Length > remaining || (Names.Equals(name, App) && entry.Length == 0))
                        throw new InvalidDataException("安装资源大小异常。");
                    remaining -= entry.Length;
                    leaves.Add(name);
                    using (Stream input = entry.Open())
                    {
                        // The shared ZIP carries portable metadata, never an installed-mode file.
                        if (name == Portable)
                        {
                            if (entry.Length > MaxPortableBytes) throw new InvalidDataException("便携清单过大。");
                            using (var buffer = new MemoryStream())
                            {
                                Copy(input, buffer, entry.Length);
                                manifest = buffer.ToArray();
                            }
                            continue;
                        }
                        using (SHA256 sha = SHA256.Create())
                        using (var hashed = new CryptoStream(input, sha, CryptoStreamMode.Read))
                        {
                            if (stage == null) Copy(hashed, Stream.Null, entry.Length);
                            else
                            {
                                string destination = Inside(stage, name);
                                EnsureDirectory(Path.GetDirectoryName(destination), null);
                                using (Stream output = File.Open(destination, FileMode.CreateNew, FileAccess.Write)) Copy(hashed, output, entry.Length);
                            }
                            files.Add(name, BitConverter.ToString(sha.Hash).Replace("-", ""));
                        }
                    }
                }
            }
        }
        var declared = ParsePortable(manifest);
        if (files.Count != declared.Count || files.Any(item => !declared.ContainsKey(item.Key) || declared[item.Key] != item.Value))
            throw new InvalidDataException("安装包与便携清单不一致。");
        if (portable)
        {
            using (Stream output = File.Open(Inside(stage, Portable), FileMode.CreateNew, FileAccess.Write))
                output.Write(manifest, 0, manifest.Length);
            using (var input = new MemoryStream(manifest)) files.Add(Portable, Digest(input));
        }
        using (Stream helper = Resource("Uninstaller"))
            if (Digest(helper) != BuildInfo.UninstallerHash) throw new InvalidDataException("卸载程序已损坏。");
        return files;
    }

    static void EnsureDirectory(string path, Stack<Action> undo)
    {
        if (Check(path, true)) return;
        EnsureDirectory(Path.GetDirectoryName(path), undo);
        if (!CreateDirectory(path, IntPtr.Zero)) throw new Win32Exception(Marshal.GetLastWin32Error());
        if (undo != null) undo.Push(delegate { DeleteEmpty(path); });
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool CreateDirectory(string path, IntPtr security);

    static void DeleteEmpty(string path)
    {
        try { if (Check(path, true)) Directory.Delete(path, false); }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    static string PrivateFolder(string parent)
    {
        string path = Inside(parent, ".newclass-" + Guid.NewGuid().ToString("N"));
        if (!Check(parent, true) || !CreateDirectory(path, IntPtr.Zero)) throw new IOException("无法创建临时文件夹 " + path);
        return path;
    }

    // Only used for our freshly created private working directories. Never recurse into the target.
    static void ClearScratch(string path)
    {
        try
        {
            if (!Check(path, true)) return;
            foreach (string item in Directory.GetFileSystemEntries(path))
            {
                FileAttributes attrs = File.GetAttributes(item);
                if ((attrs & FileAttributes.ReparsePoint) != 0) continue;
                if ((attrs & FileAttributes.Directory) != 0) ClearScratch(item);
                else if (Check(item, false)) File.Delete(item);
            }
            DeleteEmpty(path);
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
        catch (Win32Exception) { }
    }

    static void CheckOwned(string path, string expected)
    {
        if (!Check(path, false)) throw new IOException("文件已经移除 " + path);
        if ((File.GetAttributes(path) & FileAttributes.ReadOnly) != 0)
            throw new IOException("文件为只读，已停止操作 " + path);
        using (FileStream file = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.None))
            if (Digest(file) != expected) throw new IOException("文件已更改，已停止操作 " + path);
    }

    sealed class Transaction
    {
        internal readonly string Target, Stage, Backup;
        internal readonly Stack<Action> Undo = new Stack<Action>();
        readonly string work;

        internal Transaction(string root)
        {
            Target = root;
            work = PrivateFolder(root);
            Stage = Inside(work, "stage");
            Backup = Inside(work, "backup");
        }

        internal void Run(Action<Transaction> change)
        {
            bool keep = false;
            try
            {
                EnsureDirectory(Stage, null);
                EnsureDirectory(Backup, null);
                change(this);
            }
            catch (Exception cause)
            {
                while (Undo.Count > 0)
                {
                    try { Undo.Pop()(); }
                    catch (Exception) { keep = true; }
                }
                if (keep) throw new IOException("部分文件恢复失败，请保留备份目录 " + work + "\r\n" + cause.Message, cause);
                throw;
            }
            finally { if (!keep) ClearScratch(work); }
        }

        // Both moves are same-volume, non-overwriting renames. Each successful move gets its own inverse.
        void Move(string source, string destination, string hash, bool newFile)
        {
            EnsureDirectory(Path.GetDirectoryName(destination), newFile ? Undo : null);
            if (Check(destination, false)) throw new IOException("已有同名文件 " + destination);
            CheckOwned(source, hash);
            File.Move(source, destination);
            Undo.Push(delegate {
                if (Check(source, false)) throw new IOException("恢复时文件冲突 " + source);
                CheckOwned(destination, hash);
                File.Move(destination, source);
            });
        }

        internal void Apply(Dictionary<string, string> old, Dictionary<string, string> next, Action afterFirstMove)
        {
            foreach (var item in old) CheckOwned(Inside(Target, item.Key), item.Value);
            foreach (var item in next)
            {
                string path = Inside(Target, item.Key);
                if (Check(path, false) && !old.ContainsKey(item.Key)) throw new IOException("不会覆盖已有文件 " + path);
            }
            foreach (var item in old) Move(Inside(Target, item.Key), Inside(Backup, item.Key), item.Value, false);
            foreach (var item in next)
            {
                Move(Inside(Stage, item.Key), Inside(Target, item.Key), item.Value, true);
                if (afterFirstMove != null) { afterFirstMove(); afterFirstMove = null; }
            }
        }
    }

    static Dictionary<string, string> Inventory()
    {
        return new Dictionary<string, string>(Names);
    }

    // A portable checksum detects damage, not authorship. Never let a local list claim
    // arbitrary files, even under flutter_assets. Keep retired program paths for upgrades.
    static readonly HashSet<string> PortableNames = new HashSet<string>(Names) {
        App, "native_assets.json", "dartjni.dll", "flutter_windows.dll", "onnxruntime.dll", "msvcp140.dll",
        "vcruntime140.dll", "vcruntime140_1.dll", "flutter_secure_storage_windows_plugin.dll",
        @"data\icudtl.dat", @"data\app.so", @"data\captcha\ddddocr.onnx", @"data\captcha\charset.txt",
        @"data\flutter_assets\AssetManifest.bin",
        @"data\flutter_assets\FontManifest.json", @"data\flutter_assets\NativeAssetsManifest.json",
        @"data\flutter_assets\NOTICES.Z", @"data\flutter_assets\assets\campus_map.webp",
        @"data\flutter_assets\assets\desktop_icon.png", @"data\flutter_assets\fonts\MaterialIcons-Regular.otf",
        @"data\flutter_assets\packages\cupertino_icons\assets\CupertinoIcons.ttf",
        @"data\flutter_assets\packages\material_ui\shaders\ink_sparkle.frag",
        @"data\flutter_assets\shaders\ink_sparkle.frag", @"data\flutter_assets\shaders\liquid_glass.frag",
        @"data\flutter_assets\shaders\stretch_effect.frag"
    };

    static Dictionary<string, string> ParsePortable(byte[] bytes)
    {
        const string error = "便携清单缺失或损坏，请将新版 ZIP 解压到新文件夹。";
        if (bytes == null || bytes.Length == 0 || bytes[bytes.Length - 1] != '\n') throw new InvalidDataException(error);
        int start = Array.IndexOf(bytes, (byte)'\n') + 1;
        using (var body = new MemoryStream(bytes, start, bytes.Length - start))
            if (Utf8.GetString(bytes, 0, start) != "NewClass-Portable-v1\t" + Digest(body) + "\n")
                throw new InvalidDataException(error);
        var files = Inventory();
        using (var reader = new StringReader(Utf8.GetString(bytes, start, bytes.Length - start)))
        {
            string line;
            while ((line = reader.ReadLine()) != null)
            {
                string[] fields = line.Split('\t');
                if (fields.Length != 2 || !Regex.IsMatch(fields[0], "^[A-F0-9]{64}$")) throw new InvalidDataException(error);
                string name = Relative(fields[1]);
                if (!PortableNames.Contains(name) || files.ContainsKey(name)) throw new InvalidDataException(error);
                files.Add(name, fields[0]);
            }
        }
        if (!files.ContainsKey(App) || !files.ContainsKey("flutter_windows.dll") || !files.ContainsKey(@"data\app.so"))
            throw new InvalidDataException(error);
        return files;
    }

    static Dictionary<string, string> ReadPortable(string root)
    {
        string path = Inside(root, Portable);
        if (!Check(path, false) || new FileInfo(path).Length > MaxPortableBytes)
            throw new IOException("无法验证便携版文件，请将新版 ZIP 解压到新文件夹。");
        byte[] bytes = File.ReadAllBytes(path);
        var files = ParsePortable(bytes);
        using (var input = new MemoryStream(bytes)) files.Add(Portable, Digest(input));
        return files;
    }

    static void CheckStopped(string root)
    {
        string exe = Inside(root, App);
        if (!Check(exe, false)) throw new IOException("目标目录中没有 newclass.exe。");
        // Windows denies write access to a mapped executable image. Probe only this
        // target without enumerating unrelated processes, truncating or writing any bytes.
        try { using (File.Open(exe, FileMode.Open, FileAccess.ReadWrite, FileShare.None)) { } }
        catch (IOException e) { throw new IOException("无法独占访问程序，请先退出 NewClass。", e); }
        catch (UnauthorizedAccessException e) { throw new IOException("程序文件为只读或不可写，已停止操作。", e); }
    }

    static string ShortcutPath(string tag)
    {
        var folder = tag == Desktop ? Environment.SpecialFolder.DesktopDirectory : Environment.SpecialFolder.Programs;
        return Inside(Root(Environment.GetFolderPath(folder)), "NewClass.lnk");
    }

    static Dictionary<string, string> ReadManifest(string root, Dictionary<string, string> links)
    {
        string path = Inside(root, Manifest);
        string expected;
        using (RegistryKey key = Registry.CurrentUser.OpenSubKey(Key))
        {
            if (key == null || !Names.Equals(root, key.GetValue("InstallLocation") as string))
                throw new IOException("安装目录与当前用户的安装记录不一致。");
            expected = key.GetValue("ManifestSHA256") as string;
        }
        if (!Check(path, false)) throw new IOException("缺少安装清单。");
        byte[] bytes = File.ReadAllBytes(path);
        using (var stream = new MemoryStream(bytes))
            if (Digest(stream) != expected) throw new IOException("安装清单已更改，已停止操作。");
        var files = Inventory();
        using (var reader = new StringReader(Utf8.GetString(bytes)))
        {
            string line;
            while ((line = reader.ReadLine()) != null)
            {
                string[] fields = line.Split('\t');
                if (fields.Length != 2 || !Regex.IsMatch(fields[0], "^[A-F0-9]{64}$")) throw new InvalidDataException("安装清单格式错误。");
                string name = Relative(fields[1]);
                if (Names.Equals(name, Portable)) throw new InvalidDataException("安装清单含有便携版保留路径。");
                if (name == Desktop || name == StartMenu) links.Add(name, fields[0]);
                else files.Add(name, fields[0]);
            }
        }
        if (!files.ContainsKey(App) || !files.ContainsKey(Remove)) throw new InvalidDataException("安装清单不完整。");
        files.Add(Manifest, expected);
        return files;
    }

    static void Deploy(string root, bool update, bool desktop)
    {
        bool created = !Check(root, true);
        if (update) CheckStopped(root);
        else
        {
            if (!created && Directory.EnumerateFileSystemEntries(root).Any()) throw new IOException("请选择一个空文件夹，已有文件将保留。");
            using (RegistryKey key = Registry.CurrentUser.OpenSubKey(Key))
                if (key != null) throw new IOException("当前用户已经安装 NewClass，请从应用内更新或先卸载旧版本。");
        }
        bool installed = !update || Check(Inside(root, Manifest), false);
        var links = Inventory();
        var old = Inventory();
        if (update)
        {
            if (installed && Check(Inside(root, Portable), false)) throw new IOException("安装版与便携版清单冲突，已停止更新。");
            old = installed ? ReadManifest(root, links) : ReadPortable(root);
        }
        try
        {
            EnsureDirectory(root, null);
            new Transaction(root).Run(delegate(Transaction tx) {
                var next = ReadPayload(tx.Stage, !installed);
                if (installed)
                {
                    string remover = Inside(tx.Stage, Remove);
                    using (Stream input = Resource("Uninstaller"))
                    using (Stream output = File.Open(remover, FileMode.CreateNew, FileAccess.Write)) Copy(input, output, input.Length);
                    next.Add(Remove, Digest(remover));
                    if (!update)
                    {
                        AddShortcut(tx, links, StartMenu);
                        if (desktop) AddShortcut(tx, links, Desktop);
                    }
                    string manifest = Inside(tx.Stage, Manifest);
                    using (var file = File.Open(manifest, FileMode.CreateNew, FileAccess.Write))
                    using (var writer = new StreamWriter(file, Utf8))
                        foreach (var item in next.Concat(links)) writer.WriteLine(item.Value + "\t" + item.Key);
                    next.Add(Manifest, Digest(manifest));
                }
                if (update) CheckStopped(root);
                tx.Apply(old, next, null);
                if (installed) Register(tx, next[Manifest], update);
                if (update) Launch(root);
            });
        }
        catch { if (created) DeleteEmpty(root); throw; }
    }

    static void Launch(string root)
    {
        string path = Inside(root, App);
        if (!Check(path, false)) throw new IOException("无法启动 NewClass。");
        using (Process app = Process.Start(new ProcessStartInfo(path) { WorkingDirectory = root, UseShellExecute = false }))
            if (app == null) throw new IOException("无法启动 NewClass。");
    }

    static void AddShortcut(Transaction tx, Dictionary<string, string> links, string tag)
    {
        string dest = ShortcutPath(tag);
        if (Check(dest, false)) throw new IOException("快捷方式已存在，请先移走 " + dest);
        string temporary = Inside(tx.Stage, tag + ".lnk");
        dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell", true));
        dynamic shortcut = shell.CreateShortcut(temporary);
        try
        {
            shortcut.TargetPath = Inside(tx.Target, App);
            shortcut.WorkingDirectory = tx.Target;
            shortcut.Description = "NewClass";
            shortcut.Save();
        }
        finally { Marshal.FinalReleaseComObject(shortcut); Marshal.FinalReleaseComObject(shell); }
        string hash = Digest(temporary);
        File.Copy(temporary, dest, false);
        tx.Undo.Push(delegate { CheckOwned(dest, hash); File.Delete(dest); });
        links.Add(tag, hash);
    }

    static readonly string[] Values = { "DisplayName", "Publisher", "DisplayVersion", "InstallLocation", "DisplayIcon",
        "UninstallString", "NoModify", "NoRepair", "ManifestSHA256" };

    static void Register(Transaction tx, string hash, bool update)
    {
        string root = tx.Target;
        var previous = new Dictionary<string, object>();
        using (RegistryKey existing = Registry.CurrentUser.OpenSubKey(Key))
        {
            if ((existing != null) != update || (update && !Names.Equals(existing.GetValue("InstallLocation") as string, root)))
                throw new IOException("安装记录已更改。");
            if (update) foreach (string name in Values) previous[name] = existing.GetValue(name);
        }
        tx.Undo.Push(delegate {
            if (!update) { Registry.CurrentUser.DeleteSubKey(Key, false); return; }
            using (RegistryKey key = Registry.CurrentUser.CreateSubKey(Key))
                foreach (var item in previous)
                    if (item.Value == null) key.DeleteValue(item.Key, false);
                    else key.SetValue(item.Key, item.Value);
        });
        using (RegistryKey key = Registry.CurrentUser.CreateSubKey(Key))
        {
            key.SetValue("DisplayName", "NewClass");
            key.SetValue("Publisher", "adnogpu");
            key.SetValue("DisplayVersion", BuildInfo.Version);
            key.SetValue("InstallLocation", root);
            key.SetValue("DisplayIcon", Inside(root, App));
            key.SetValue("UninstallString", "\"" + Inside(root, Remove) + "\" --uninstall");
            key.SetValue("NoModify", 1);
            key.SetValue("NoRepair", 1);
            key.SetValue("ManifestSHA256", hash);
        }
    }

    static void RemoveLink(Transaction tx, string tag, string hash)
    {
        string path = ShortcutPath(tag);
        if (!Check(path, false) || Digest(path) != hash) return;
        string saved = Inside(tx.Backup, tag + ".lnk");
        File.Copy(path, saved, false);
        CheckOwned(path, hash);
        File.Delete(path);
        tx.Undo.Push(delegate { File.Copy(saved, path, false); });
    }

    // Match only the two REG_SZ commands written by SetStartup in flutter_window.cpp.
    static bool ClearStartup(string root)
    {
        try
        {
            string command = "\"" + Inside(root, App) + "\"";
            using (RegistryKey run = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run", true))
            {
                if (run == null) return true;
                string value = run.GetValue("NewClass", null, RegistryValueOptions.DoNotExpandEnvironmentNames) as string;
                if ((value == command || value == command + " --mini") && run.GetValueKind("NewClass") == RegistryValueKind.String)
                    run.DeleteValue("NewClass", false);
            }
            return true;
        }
        catch (IOException) { return false; }
        catch (UnauthorizedAccessException) { return false; }
        catch (System.Security.SecurityException) { return false; }
    }

    static void Uninstall()
    {
        string root = Root(Path.GetDirectoryName(Self));
        var links = Inventory();
        var old = ReadManifest(root, links);
        if (!Names.Equals(Inside(root, Remove), Self) || Digest(Self) != old[Remove]) throw new IOException("卸载程序与清单不符。");
        if (MessageBox.Show("要卸载 NewClass 吗？\r\n用户数据及改动过的文件将保留。", "卸载 NewClass",
            MessageBoxButtons.YesNo, MessageBoxIcon.Question, MessageBoxDefaultButton.Button2) != DialogResult.Yes) return;
        if (Check(Inside(root, App), false)) CheckStopped(root);
        string selfHash = old[Remove];
        old.Remove(Remove);
        foreach (string name in old.Keys.ToList())
        {
            string path = Inside(root, name);
            if (!Check(path, false) || Digest(path) != old[name]) old.Remove(name);
        }
        new Transaction(root).Run(delegate(Transaction tx) {
            tx.Apply(old, Inventory(), null);
            foreach (var item in links) RemoveLink(tx, item.Key, item.Value);
            Registry.CurrentUser.DeleteSubKey(Key);
        });
        var dirs = new HashSet<string>(Names);
        foreach (string file in old.Keys)
            for (string dir = Path.GetDirectoryName(Inside(root, file)); !Names.Equals(dir, root); dir = Path.GetDirectoryName(dir))
                dirs.Add(dir);
        foreach (string dir in dirs.OrderByDescending(d => d.Length)) DeleteEmpty(dir);
        string message = "NewClass 已卸载。";
        if (!ClearStartup(root)) message += "请检查开机启动项。";
        if (!ScheduleSelfRemoval(selfHash)) message += "退出后可手动删除卸载程序。";
        MessageBox.Show(message, "NewClass");
    }

    // Windows locks the running image. A non-elevated, noninteractive helper deletes only this
    // exact hash after exit, rechecking all ancestors. Never pass a target path through cmd.exe.
    static bool ScheduleSelfRemoval(string hash)
    {
        try
        {
            string script = @"
$ErrorActionPreference='Stop'
Wait-Process -Id " + Process.GetCurrentProcess().Id + @" -ErrorAction SilentlyContinue
$p=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('" + Convert.ToBase64String(Utf8.GetBytes(Self)) + @"'))
$d=[IO.Path]::GetDirectoryName($p)
for($i=$p;$i;$i=[IO.Path]::GetDirectoryName($i)) {
 if ([IO.File]::GetAttributes($i) -band [IO.FileAttributes]::ReparsePoint) {exit 1}
}
if ((Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -eq '" + hash + @"') {
 [IO.File]::Delete($p)
 try { [IO.Directory]::Delete($d,$false) } catch {}
}";
            string powershell = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
            var start = new ProcessStartInfo(powershell, "-NoProfile -NonInteractive -EncodedCommand " +
                Convert.ToBase64String(Encoding.Unicode.GetBytes(script))) {
                CreateNoWindow = true, UseShellExecute = false, WorkingDirectory = Environment.SystemDirectory };
            using (Process helper = Process.Start(start)) return helper != null;
        }
        catch (Exception) { return false; }
    }

    // This mode has no target parameter, never launches the fixture and never uses shell integration.
    static void TestRollback()
    {
        string root = PrivateFolder(Root(Path.GetTempPath()));
        try
        {
            string exe = Inside(root, App);
            string data = Inside(root, @"data\app.so");
            string other = Inside(root, @"data\我的笔记.txt");
            EnsureDirectory(Path.GetDirectoryName(data), null);
            File.WriteAllText(exe, "old executable");
            File.WriteAllText(data, "old library");
            File.WriteAllText(other, "user file");
            string userHash = Digest(other);
            var old = Inventory();
            old.Add(App, Digest(exe));
            old.Add(@"data\app.so", Digest(data));
            var injected = new IOException("模拟文件替换失败");
            try
            {
                new Transaction(root).Run(delegate(Transaction tx) {
                    File.WriteAllText(Inside(tx.Stage, App), "new executable");
                    var next = Inventory();
                    next.Add(App, Digest(Inside(tx.Stage, App)));
                    tx.Apply(old, next, delegate { throw injected; });
                });
                throw new IOException("未触发模拟失败。");
            }
            catch (IOException error) { if (error != injected) throw; }
            foreach (var item in old) CheckOwned(Inside(root, item.Key), item.Value);
            CheckOwned(other, userHash);
            if (Directory.GetFileSystemEntries(root).Length != 2) throw new IOException("回滚留下了意外文件。");
        }
        finally { ClearScratch(root); }
    }

    sealed class SetupForm : Form
    {
        internal int Result = 3;
        readonly TextBox target = new TextBox { Dock = DockStyle.Fill };
        readonly CheckBox desktop = new CheckBox { AutoSize = true, Text = "创建桌面快捷方式", Checked = true };
        readonly Button browse = new Button { Text = "浏览…", AutoSize = true };
        readonly Button install = new Button { Text = "安装", Width = 100, Height = 34 };
        readonly Button cancel = new Button { Text = "取消", Width = 88, Height = 34 };
        readonly ProgressBar progress = new ProgressBar { Dock = DockStyle.Fill, Visible = false, Style = ProgressBarStyle.Marquee };
        bool busy;

        internal SetupForm()
        {
            Text = "安装 NewClass";
            Icon = Icon.ExtractAssociatedIcon(Self);
            Font = new Font("Microsoft YaHei UI", 9F);
            AutoScaleMode = AutoScaleMode.Dpi;
            ClientSize = new Size(550, 286);
            MaximizeBox = false;
            FormBorderStyle = FormBorderStyle.FixedDialog;
            StartPosition = FormStartPosition.CenterScreen;
            target.Text = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", "NewClass");
            var panel = new TableLayoutPanel { Dock = DockStyle.Fill, Padding = new Padding(20), ColumnCount = 2, RowCount = 7 };
            panel.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            panel.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            var heading = new Label { AutoSize = true, Text = "安装 NewClass  " + BuildInfo.Version, Font = new Font(Font.FontFamily, 15F, FontStyle.Bold) };
            var note = new Label { AutoSize = true, Text = "仅为当前用户安装，并在开始菜单中创建快捷方式。" };
            panel.Controls.Add(heading, 0, 0); panel.SetColumnSpan(heading, 2);
            panel.Controls.Add(note, 0, 1); panel.SetColumnSpan(note, 2);
            panel.Controls.Add(new Label { Text = "安装位置", AutoSize = true, Margin = new Padding(3, 12, 3, 3) }, 0, 2);
            panel.Controls.Add(target, 0, 3); panel.Controls.Add(browse, 1, 3);
            panel.Controls.Add(desktop, 0, 4);
            panel.Controls.Add(progress, 0, 5); panel.SetColumnSpan(progress, 2);
            var buttons = new FlowLayoutPanel { Dock = DockStyle.Fill, AutoSize = true, FlowDirection = FlowDirection.RightToLeft };
            buttons.Controls.Add(cancel); buttons.Controls.Add(install);
            panel.Controls.Add(buttons, 0, 6); panel.SetColumnSpan(buttons, 2);
            Controls.Add(panel);
            AcceptButton = install;
            CancelButton = cancel;
            cancel.Click += delegate { Close(); };
            browse.Click += delegate {
                using (var picker = new FolderBrowserDialog { Description = "选择安装 NewClass 的空文件夹", SelectedPath = target.Text })
                    if (picker.ShowDialog(this) == DialogResult.OK) target.Text = picker.SelectedPath;
            };
            install.Click += Install;
            FormClosing += delegate(object sender, FormClosingEventArgs e) { e.Cancel = busy; };
        }

        async void Install(object sender, EventArgs args)
        {
            string folder = target.Text;
            bool shortcut = desktop.Checked;
            busy = progress.Visible = true;
            install.Enabled = cancel.Enabled = browse.Enabled = target.Enabled = desktop.Enabled = false;
            try
            {
                await System.Threading.Tasks.Task.Run(delegate { Deploy(Root(folder), false, shortcut); });
                Result = 0;
                busy = false;
                if (MessageBox.Show(this, "安装完成。现在启动 NewClass 吗？", "NewClass", MessageBoxButtons.YesNo,
                    MessageBoxIcon.Information) == DialogResult.Yes)
                {
                    try { Launch(Root(folder)); }
                    catch (Exception e) { MessageBox.Show(this, e.Message, "启动失败"); }
                }
                Close();
            }
            catch (Exception e)
            {
                busy = progress.Visible = false;
                install.Enabled = cancel.Enabled = browse.Enabled = target.Enabled = desktop.Enabled = true;
                MessageBox.Show(this, e.Message, "安装失败", MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
        }
    }
}
