using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using Microsoft.Win32.SafeHandles;

namespace GodotDotnetMcp.DotnetBridge;

// Pin every Windows parent against renames. On Unix all mutations are relative
// to an opened directory descriptor, including cleanup after a failed publish.
internal sealed class ResponseDirectory : IDisposable
{
    private readonly List<SafeFileHandle> parents = new();
    private readonly string directory;
    private int Descriptor => parents[^1].DangerousGetHandle().ToInt32();

    private ResponseDirectory(string directory) => this.directory = directory;

    public static ResponseDirectory Open(string directory)
    {
        var result = new ResponseDirectory(directory);
        try
        {
            var root = Path.GetPathRoot(directory)!;
            var current = root;
            if (!OperatingSystem.IsWindows())
            {
                if (!OperatingSystem.IsLinux() && !OperatingSystem.IsMacOS())
                    throw new PlatformNotSupportedException("response_json_file_unsupported_platform");
                result.parents.Add(CheckedHandle(open(root, DirectoryFlags)));
            }
            foreach (var part in directory[root.Length..].Split(Path.DirectorySeparatorChar, StringSplitOptions.RemoveEmptyEntries))
            {
                current = Path.Combine(current, part);
                if (OperatingSystem.IsWindows())
                {
                    Directory.CreateDirectory(current);
                    const uint backupSemantics = 0x02000000;
                    const uint openReparsePoint = 0x00200000;
                    var handle = CreateFileW(current, 0, FileShare.ReadWrite, IntPtr.Zero,
                        FileMode.Open, backupSemantics | openReparsePoint, IntPtr.Zero);
                    if (handle.IsInvalid)
                        throw new Win32Exception(Marshal.GetLastPInvokeError());
                    result.parents.Add(handle);
                    if ((File.GetAttributes(handle) & (FileAttributes.ReparsePoint | FileAttributes.Directory)) != FileAttributes.Directory)
                        throw new UnauthorizedAccessException("response_json_file_reparse_point");
                }
                else
                {
                    var fd = openat(result.Descriptor, part, DirectoryFlags, 0);
                    if (fd < 0 && Marshal.GetLastPInvokeError() == 2) // ENOENT
                    {
                        if (mkdirat(result.Descriptor, part, 0x1C0) != 0 && Marshal.GetLastPInvokeError() != 17)
                            throw new Win32Exception(Marshal.GetLastPInvokeError());
                        fd = openat(result.Descriptor, part, DirectoryFlags, 0);
                    }
                    result.parents.Add(CheckedHandle(fd));
                }
            }
            return result;
        }
        catch
        {
            result.Dispose();
            throw;
        }
    }

    public FileStream Create(string name)
    {
        if (OperatingSystem.IsWindows())
        {
            using var identity = WindowsIdentity.GetCurrent();
            var user = identity.User ?? throw new UnauthorizedAccessException("response_json_file_missing_identity");
            var security = new FileSecurity();
            security.SetAccessRuleProtection(isProtected: true, preserveInheritance: false);
            security.AddAccessRule(new FileSystemAccessRule(user, FileSystemRights.FullControl, AccessControlType.Allow));
            var staged = new FileInfo(Path.Combine(directory, name));
            return staged.Create(FileMode.CreateNew, FileSystemRights.Write, FileShare.None, 4096, FileOptions.None, security);
        }
        // O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, mode 0600 even during staging.
        var flags = OperatingSystem.IsMacOS() ? 0x1000A01 : 0x800C1;
        var fd = OperatingSystem.IsMacOS() && RuntimeInformation.ProcessArchitecture == Architecture.Arm64
            ? OpenAtAppleArm64(Descriptor, name, flags, 0, 0, 0, 0, 0, 0x180)
            : openat(Descriptor, name, flags, 0x180);
        var handle = CheckedHandle(fd);
        return new FileStream(handle, FileAccess.Write);
    }

    public void Publish(string source, string destination)
    {
        if (OperatingSystem.IsWindows())
            File.Move(Path.Combine(directory, source), Path.Combine(directory, destination), overwrite: true);
        else if (renameat(Descriptor, source, Descriptor, destination) != 0)
            throw new Win32Exception(Marshal.GetLastPInvokeError());
    }

    public void Delete(string name)
    {
        if (OperatingSystem.IsWindows())
            File.Delete(Path.Combine(directory, name));
        else if (unlinkat(Descriptor, name, 0) != 0)
            throw new Win32Exception(Marshal.GetLastPInvokeError());
    }

    public void Dispose()
    {
        for (var i = parents.Count - 1; i >= 0; i--)
            parents[i].Dispose();
    }

    // O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC, plus Linux O_PATH for search-only ancestors.
    private static int DirectoryFlags => OperatingSystem.IsMacOS() ? 0x1100100 : 0x2B0000;

    private static SafeFileHandle CheckedHandle(int fd) => fd < 0
        ? throw new Win32Exception(Marshal.GetLastPInvokeError())
        : new SafeFileHandle((IntPtr)fd, ownsHandle: true);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    private static extern SafeFileHandle CreateFileW(string path, uint access, FileShare share,
        IntPtr security, FileMode mode, uint flags, IntPtr template);

    [DllImport("libc", SetLastError = true)]
    private static extern int open(string path, int flags);
    [DllImport("libc", SetLastError = true)]
    private static extern int openat(int dir, string name, int flags, uint mode);
    // Darwin arm64 passes the first variadic argument on the stack. Reserve
    // x3 through x7 so the mode occupies the first stack slot in this binding.
    [DllImport("libc", EntryPoint = "openat", SetLastError = true)]
    private static extern int OpenAtAppleArm64(int dir, string name, int flags,
        nint x3, nint x4, nint x5, nint x6, nint x7, uint mode);
    [DllImport("libc", SetLastError = true)]
    private static extern int mkdirat(int dir, string name, uint mode);
    [DllImport("libc", SetLastError = true)]
    private static extern int renameat(int sourceDir, string source, int destinationDir, string destination);
    [DllImport("libc", SetLastError = true)]
    private static extern int unlinkat(int dir, string name, int flags);
}
