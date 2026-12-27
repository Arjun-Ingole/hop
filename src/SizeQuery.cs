using System;
using System.Management;
using System.Threading;
using System.Threading.Tasks;

namespace Hop
{
    public sealed class PartitionSupportedSizeResult
    {
        public long SizeMin;
        public long SizeMax;
        public DateTime Finished;
    }

    /// <summary>
    /// Calls MSFT_Partition.GetSupportedSize() directly through WMI on a background thread instead of
    /// spawning a fresh PowerShell runspace and loading the Storage module for every query.
    /// Exposes IsCompleted and AsyncWaitHandle so Drives.ps1 can wait on it the same way as BeginInvoke.
    /// </summary>
    public sealed class SizeQuery : IDisposable
    {
        readonly Task<PartitionSupportedSizeResult> task;
        readonly ManualResetEventSlim done = new ManualResetEventSlim(false);
        volatile bool cancelled;

        public DateTime Started { get; }
        public bool IsCompleted => task.IsCompleted;
        public WaitHandle AsyncWaitHandle => done.WaitHandle;

        SizeQuery(int diskNumber, int partitionNumber)
        {
            Started = DateTime.UtcNow;
            task = Task.Run(() =>
            {
                try
                {
                    return Query(diskNumber, partitionNumber);
                }
                finally
                {
                    done.Set();
                }
            });
        }

        public static SizeQuery Start(int diskNumber, int partitionNumber) => new SizeQuery(diskNumber, partitionNumber);

        public PartitionSupportedSizeResult End() => task.GetAwaiter().GetResult();

        public void Cancel() => cancelled = true;

        public void Dispose()
        {
            // Keep the WaitHandle alive until the background WMI call finishes so finally { done.Set(); } never throws.
            if (task.IsCompleted) done.Dispose();
            else task.ContinueWith(_ => { try { done.Dispose(); } catch { } });
        }

        PartitionSupportedSizeResult Query(int diskNumber, int partitionNumber)
        {
            var scope = new ManagementScope(@"\\.\root\Microsoft\Windows\Storage");
            scope.Connect();
            var query = new ObjectQuery($"SELECT * FROM MSFT_Partition WHERE DiskNumber = {diskNumber} AND PartitionNumber = {partitionNumber}");
            using (var searcher = new ManagementObjectSearcher(scope, query))
            using (var results = searcher.Get())
            {
                foreach (ManagementObject partition in results)
                {
                    using (partition)
                    {
                        if (cancelled) throw new OperationCanceledException();
                        using (var outParams = partition.InvokeMethod("GetSupportedSize", null, null))
                        {
                            uint code = outParams?["ReturnValue"] != null ? Convert.ToUInt32(outParams["ReturnValue"]) : 1u;
                            if (code != 0)
                            {
                                string desc = null;
                                if (outParams?["ExtendedStatus"] is ManagementBaseObject ext)
                                    desc = ext["Description"] as string ?? ext["Message"] as string;
                                var ex = new InvalidOperationException(string.IsNullOrWhiteSpace(desc) ? $"Windows couldn't say how far this partition can shrink (StorageWMI {code})." : desc);
                                ex.Data["ErrorId"] = $"StorageWMI {code}";
                                throw ex;
                            }
                            return new PartitionSupportedSizeResult
                            {
                                SizeMin = Convert.ToInt64(outParams["SizeMin"]),
                                SizeMax = Convert.ToInt64(outParams["SizeMax"]),
                                Finished = DateTime.UtcNow,
                            };
                        }
                    }
                }
            }
            return null;
        }
    }
}
