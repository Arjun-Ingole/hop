using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using System.Windows.Forms;
using static Hop.Theme;

namespace Hop
{
    sealed partial class MainForm
    {
        // --- Choose -----------------------------------------------------------------------

        const int StuckWorthExplainingGB = 20;
        const int RoomRestartWaitSeconds = 60;

        static string WindowsLetter
        {
            get
            {
                string windows = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
                return !string.IsNullOrEmpty(windows) ? windows.Substring(0, 1) : "C";
            }
        }

        string roomLetter;  // Make room has run on this drive, and its settings go back on when hop closes

        bool roomMade => roomLetter != null;

        bool RoomMadeHere => roomLetter != null && roomLetter == target.Letter;

        /// <summary>Linux's room on the chosen drive, less the download if that's going there too.</summary>
        int MaxLinuxGB => MaxLinuxGBOn(target);

        /// <summary>
        /// Free space after the drive, plus what the drive can give up. The download goes inside the drive, so it only
        /// costs what the drive could give up, never the free space after it. That's what the engine finds once the
        /// download is there, so the size chosen here is the size it plans for.
        /// </summary>
        int MaxLinuxGBOn(DriveChoice drive) => LinuxGBFrom(drive, 0);

        /// <summary>The same, with more the drive could give up once Make room or the shrink tool has freed it.</summary>
        int LinuxGBFrom(DriveChoice drive, int moreGB) =>
            drive.TailFreeGB + Math.Max(0, ShrinkableGB(drive) + moreGB - (DownloadGoesOn(drive) ? IsoDownloadGB : 0)) - ExpectedInstallerGB;

        static int ShrinkableGB(DriveChoice drive) => Math.Max(0, drive.UsableGB - drive.TailFreeGB);

        const long Gib = 1024L * 1024 * 1024;

        /// <summary>
        /// What Make room, the shrink tool and deleting restore points set aside after the drive: Linux, its installer and a
        /// little spare. The download isn't in it: it goes inside the drive, which keeps that much free instead.
        /// </summary>
        long RoomWantedBytes => (linuxGB + ExpectedInstallerGB + RoomSpareGB) * Gib;

        long RoomKeepFreeBytes => DownloadGoesOn(target) ? IsoDownloadGB * Gib : 0;

        bool DownloadGoesOn(DriveChoice drive)
        {
            var download = DownloadSpotFor(drive);
            return isoPath == null && (download != null ? download.Letter == drive.Letter : drive.IsWindows);
        }

        /// <summary>Stuck space under this isn't worth a restart, and Windows' own figures wander by about that much.</summary>
        const int RoomWorthGB = 5;

        /// <summary>
        /// More than the installer is expected to take, which Make room sets aside too: Omarchy's needs a second partition,
        /// and once hibernation is back on, Windows may not shrink the drive any further.
        /// </summary>
        const int RoomSpareGB = 4;

        int roomWantedGB;   // the Linux size Make room was for, which it comes back with

        /// <summary>Make room can still get Linux more of this drive than Windows releases now.</summary>
        bool RoomCanHelp => target.Blocker == null && !target.IsFreeSpace && !fullDisk && target.StuckGB >= RoomWorthGB && (!RoomTriedHere || MovingUnfinished);

        /// <summary>Windows' own Make room has run on this drive, now or before, and fell short: the shrink tool is what's left.</summary>
        bool RoomTriedHere => RoomMadeHere || (startup.ShrinkReady && startup.RoomTriedLetter != null && startup.RoomTriedLetter == target.Letter);

        /// <summary>
        /// Once Windows' own way has been tried here and it still keeps space back, hop's shrink tool can get it from outside
        /// Windows. Encryption is checked again, per drive, before anything changes.
        /// </summary>
        bool OfflineCanHelp => startup.ShrinkReady && target.Blocker == null && !target.IsFreeSpace && !fullDisk && target.StuckGB >= RoomWorthGB
            && !RoomCanHelp && RoomTriedHere && !(target.IsWindows && startup.BitLockerOn);

        /// <summary>The most Linux could have here: what Windows releases now, and with Make room, the stuck space too.</summary>
        int ReachLinuxGB => LinuxGBFrom(target, RoomCanHelp || OfflineCanHelp ? target.StuckGB : 0);

        /// <summary>What the engine will make. A download's real size isn't known until it's here.</summary>
        int ExpectedInstallerGB
        {
            get
            {
                if (isoPath == null) return InstallerGB;
                try { return Engine.InstallerGBFor(new FileInfo(isoPath).Length); }
                catch (Exception) { return InstallerGB; }
            }
        }

        DownloadDrive DownloadSpot => DownloadSpotFor(target);

        /// <summary>
        /// The Downloads folder as ever, unless it's short of room, or filling it would leave
        /// too little for Linux. Then whichever other drive has the most free.
        /// </summary>
        DownloadDrive DownloadSpotFor(DriveChoice drive)
        {
            var drives = startup.DownloadDrives;
            if (isoPath != null || drives == null || drives.Count == 0) return null;
            var picked = drives.FirstOrDefault(d => d.Letter == pickedDownload);
            if (picked != null) return picked;

            int room = IsoDownloadGB + 1;
            var usual = drives.FirstOrDefault(d => d.IsDefault);
            var other = drives.Where(d => d.Letter != drive.Letter && d.FreeGB >= room).OrderByDescending(d => d.FreeGB).FirstOrDefault();
            bool squeezes = usual != null && usual.Letter == drive.Letter && drive.TailFreeGB + Math.Max(0, ShrinkableGB(drive) - IsoDownloadGB) - InstallerGB < MinLinuxGB;
            if (usual != null && usual.FreeGB >= room && !(squeezes && other != null)) return usual;
            return other ?? usual;
        }

        /// <summary>What hop can fall back on if it can't list the drives: the same C: as ever.</summary>
        DriveChoice WindowsDrive => startup.Drives.FirstOrDefault(d => d.IsWindows) ?? startup.WindowsFallback;

        /// <summary>C: as ever, unless Make room is part way through elsewhere, or C: can't be used at all.</summary>
        async Task ChooseFirstTargetAsync()
        {
            target = startup.Drives.FirstOrDefault(d => !string.IsNullOrEmpty(startup.RoomLetter) && d.Letter == startup.RoomLetter) ?? WindowsDrive;
            if (target.Blocker != null)
                target = startup.Drives.FirstOrDefault(d => d.Blocker == null) ?? target;
            // Restart, Undo and Clean up don't need it, and it can take minutes. ShowChoose asks when it's needed.
            // A drive still being measured when hop opens is measured behind the screen, which can be used meanwhile.
            // Waiting for the shrink tool's restart doesn't need it either, and its buttons mustn't queue behind it.
            if (startup.Status == "none" && startup.ShrinkPhase != "waiting")
            {
                if (target.Estimated && target.Blocker == null) StartBackgroundMeasure();
                else await MeasureTargetAsync();
            }
        }

        Task backgroundMeasure;   // Windows working out how far a drive shrinks, while the screen can be used
        string backgroundId;      // which drive that is
        int chooseScreen = -1;    // the screen number ShowChoose last drew, so an answer only redraws that

        bool MeasuringHere => backgroundMeasure != null && !backgroundMeasure.IsCompleted && backgroundId == target?.Id;

        void StartBackgroundMeasure()
        {
            backgroundId = target.Id;
            measureError = null;
            backgroundMeasure = MeasureInBackgroundAsync(target.Id);
        }

        async Task MeasureInBackgroundAsync(string id)
        {
            await Task.Yield();
            bool stopped = false;
            try
            {
                var measured = await engine.GetDriveSpaceAsync(id);
                DriveChoice.Remember(startup.Drives, measured);
                if (target?.Id == id) { target = measured; measureError = null; }
            }
            // Stopped so another drive could be measured. Windows carries on with this one, for when it's chosen again.
            catch (System.Management.Automation.PipelineStoppedException) { stopped = true; }
            catch (Exception ex) { if (target?.Id == id) measureError = Describe(ex); }
            finally { if (backgroundId == id) backgroundId = null; }
            if (stopped) return;
            ShowMeasured(id);
        }

        /// <summary>
        /// Only the screen it was waiting for: anything since, such as a warning, stays as it is. With a list open it waits
        /// for that to close, so nothing moves under someone who is choosing.
        /// </summary>
        void ShowMeasured(string id)
        {
            var list = ListPicker.Open;
            if (list != null)
            {
                // After the choice itself, which draws the screen again and makes this one unnecessary.
                list.Closed += (s, e) => { if (IsHandleCreated && !IsDisposed) BeginInvoke((Action)(() => ShowMeasured(id))); };
                return;
            }
            if (target?.Id == id && screen == chooseScreen && !busy) ShowChoose();
        }

        /// <summary>One question at a time goes to the engine, so another drive's waits until this one stops.</summary>
        async Task StopBackgroundMeasureAsync()
        {
            if (backgroundMeasure == null || backgroundMeasure.IsCompleted) return;
            engine.StopIfRunning("Get-DriveSpace");
            try { await backgroundMeasure; } catch { }
        }

        string measureError;   // why Windows couldn't say how far the chosen drive shrinks

        /// <summary>
        /// Windows is only asked how far a drive really shrinks once it has been chosen, because that
        /// can take a while. Not knowing only stops installing there: it must not hide Undo.
        /// </summary>
        async Task MeasureTargetAsync()
        {
            measureError = null;
            if (!target.Estimated || target.Blocker != null) return;
            try
            {
                target = await engine.GetDriveSpaceAsync(target.Id);
                DriveChoice.Remember(startup.Drives, target);
            }
            catch (Exception ex) { measureError = Describe(ex); }
        }

        /// <summary>Reads the PC again and keeps the same drive chosen, if it's still there.</summary>
        async Task ReloadAsync()
        {
            // The work before this is done, so closing hop now is as safe as while it first reads the PC.
            reading = true;
            startup = await engine.GetStartupInfoAsync();
            target = startup.Drives.FirstOrDefault(d => d.Id == target?.Id) ?? WindowsDrive;
            await MeasureTargetAsync();
        }

        /// <summary>Another drive with room for Linux, for when this one hasn't any.</summary>
        DriveChoice BetterDrive => startup.Drives
            .Where(d => d.Id != target.Id && d.Blocker == null && MaxLinuxGBOn(d) >= MinLinuxGB && !SecondDiskStops(d))
            .OrderByDescending(d => d.UsableGB).FirstOrDefault();

        bool HasDriveChoice => FullDiskOffered || startup.Drives.Count > 1 || (isoPath == null && startup.DownloadDrives.Count(d => d.FreeGB > IsoDownloadGB) > 1);

        bool SecondDiskStops(DriveChoice drive) => selected != null && !drive.OnWindowsDisk
            && (selected.WindowsDiskOnly || (selected.SecondDiskOwnIsoOnly && isoPath == null));

        Run[] WhereLine(bool picker, Color brand)
        {
            if (!HasDriveChoice)
                return new[] { Run.Gray("next to Windows, with"), Run.Black(linuxGB + " GB") };
            string size = linuxGB + " GB";
            return new[]
            {
                Run.Gray("on"),
                new Run { Text = sentence.FitName(target.Kind == "disk" ? target.Title : target.InSentence, picker, "on", "with", size), Color = Ink, Picker = picker, Underline = brand },
                Run.Gray("with"),
                Run.Black(size),
            };
        }

        void ShowChoose()
        {
            fullDisk = false;
            var system = Current;
            bool usable = target.Blocker == null;
            bool measuring = usable && target.Estimated && MeasuringHere;
            // Only an estimate so far, and nobody has asked Windows: nothing here is offered on a guess.
            if (usable && target.Estimated && measureError == null && !measuring)
            {
                _ = UseDriveAsync(target);
                return;
            }
            bool enoughSpace = usable && MaxLinuxGB >= MinLinuxGB;
            bool secureBootStops = selected != null && selected.SecureBootOff && startup.SecureBoot;
            bool secondDiskStops = usable && SecondDiskStops(target);
            bool unmeasured = usable && target.Estimated && measureError != null;
            bool refused = selected != null && selected.Refused != null;
            bool systemStops = refused || secureBootStops || secondDiskStops || unmeasured;
            // One size to pick, whether Windows releases it now or Make room has to get it first.
            bool roomCanHelp = usable && (RoomCanHelp || OfflineCanHelp);
            bool reachable = usable && ReachLinuxGB >= MinLinuxGB;
            linuxGB = reachable ? Math.Max(MinLinuxGB, Math.Min(ReachLinuxGB, linuxGB)) : MinLinuxGB;
            bool needRoom = roomCanHelp && linuxGB > MaxLinuxGB && !systemStops;

            // The drive has the room, but Windows can't release it. Deleting files wouldn't help.
            bool stuck = usable && !enoughSpace && !target.IsFreeSpace && LinuxGBFrom(target, target.StuckGB) >= MinLinuxGB;
            var better = enoughSpace ? null : BetterDrive;
            // What Make room was for, once it's done: all of it, or what Windows still keeps.
            int wanted = RoomMadeHere || AsideHere ? Math.Max(roomWantedGB, startup.RoomAsideWantedGB) : 0;
            bool otherDrive = startup.Drives.Any(d => d.Id != target.Id);

            string noteText;
            if (!usable)
                noteText = target.Blocker;
            else if (refused)
                noteText = selected.Refused;
            else if (secureBootStops)
                noteText = $"{system.Name} doesn't start with Secure Boot on. Turn it off in this PC's BIOS, which hop can take you to, or pick another system.";
            else if (secondDiskStops)
                noteText = $"hop hasn't got {system.Name} to finish on a second disk yet. Choose a drive on the disk Windows is on, or another system.";
            else if (unmeasured)
                noteText = $"hop couldn't work out how much room {target.InSentence} can give up. {measureError} {(otherDrive ? "Choose another drive, or open hop again." : "Open hop again.")}";
            else if (needRoom && MovingUnfinished && enoughSpace)
                noteText = $"Windows has released {MaxLinuxGB} GB for Linux so far, not the {linuxGB} GB you chose. {StuckReason()}";
            else if (needRoom && !(!enoughSpace && better != null))
                noteText = RoomNeededNote();
            else if (stuck)
                noteText = StuckNote(better);
            else if (enoughSpace && wanted > MaxLinuxGB && linuxGB == MaxLinuxGB)
                noteText = $"Windows released {MaxLinuxGB} GB for Linux, not the {wanted} GB you chose. {StuckReason()}";
            else if (enoughSpace && AsideHere)
                noteText = $"Make room set aside {startup.RoomAsideGB} GB for Linux. Nothing else changes until you click Install.";
            else if (!enoughSpace && better != null)
                noteText = $"{target.Title} doesn't have room for Linux. {better.Title} on {better.DiskName} has {(better.Estimated ? "about " : "")}{better.UsableGB} GB to spare.";
            else if (!enoughSpace && target.IsFreeSpace)
                noteText = $"This free space is about {MinLinuxGB - MaxLinuxGB} GB too small. Choose another drive.";
            else if (!enoughSpace)
                noteText = $"{target.Title} needs about {MinLinuxGB - MaxLinuxGB} GB more free space. Delete some files or empty the Recycle Bin, then open hop again.{(target.IsWindows && startup.BitLockerOn ? " BitLocker is on for this drive, so have your recovery key ready." : "")}";
            else if (isoPath != null)
                noteText = $"Your file, {Path.GetFileName(isoPath)}. Nothing on your disk changes until you click Install.";
            else
            {
                var download = DownloadSpot;
                string saved = download != null && !download.IsDefault ? $" to drive {download.Letter}:" : "";
                noteText = $"{system.Name}{(system.Version != null ? " " + system.Version : "")}, downloaded from {system.Source}{saved}. Nothing on your disk changes until you click Install.";
            }

            if (measuring)
            {
                // The estimate shows, and the systems and drives can be chosen. Nothing that changes the disk is offered until Windows answers.
                string letter = string.IsNullOrEmpty(target.Letter) ? "the drive" : $"drive {target.Letter}:";
                if (!(refused || secureBootStops || secondDiskStops))
                    noteText = $"Windows is still working out how much room {target.InSentence} can give up, which can take a few minutes on a big drive. You can choose a system or another drive meanwhile.";
                ConfigureDrive(DriveMode.Edit, system);
                Arrange(new[]
                {
                    new[] { Run.Gray("Install"), new Run { Text = system.Name, Color = Ink, Logo = LogoFor(selected), Picker = true, Underline = system.Color } },
                    WhereLine(true, Hairline),
                }, noteText, refused || secureBootStops || secondDiskStops ? Danger : Secondary, drive, 64);
                Footer(otherDrive ? "Choose another drive" : null, otherDrive ? OpenDrivePicker : (Action)null, $"Checking {letter}…", null);
                chooseScreen = screen;
                return;
            }

            // Nothing has gone wrong yet if hop can still clear the way, so it doesn't read as an error.
            bool calm = (enoughSpace || needRoom || (stuck && (!RoomMadeHere || target.BlockerKind == "restore"))) && !systemStops;
            ConfigureDrive(stuck && !roomCanHelp ? DriveMode.Stuck : DriveMode.Edit, system);
            Arrange(new[]
            {
                new[] { Run.Gray("Install"), new Run { Text = system.Name, Color = Ink, Logo = LogoFor(selected), Picker = true, Underline = system.Color } },
                WhereLine(true, Hairline),
            }, noteText, calm ? Secondary : Danger, usable ? drive : null, 64);

            Action install = enoughSpace && !needRoom && !systemStops ? () => _ = CheckThenConfirmAsync() : (Action)null;
            string primaryText = "Install";
            Action primaryAction = install;
            if (secureBootStops && usable && !refused && !secondDiskStops)
            {
                primaryText = "Turn off Secure Boot";
                primaryAction = () => _ = ShowTurnOffSecureBootAsync();
            }
            else if (better != null && !systemStops)
            {
                primaryText = $"Use {better.InSentence}";
                primaryAction = () => _ = UseDriveAsync(better);
            }
            else if (needRoom && MovingUnfinished)
            {
                primaryText = "Move files again";
                primaryAction = () => _ = MoveFilesAgainAsync();
            }
            else if (needRoom)
            {
                // The size chosen is past what Windows releases, so getting it is what comes next.
                primaryText = "Make room";
                primaryAction = MakeRoomNext;
            }

            // The button is for the other drive then, so this link is the only way to Make room here.
            if (usable && !secondDiskStops && !unmeasured && needRoom && better != null)
                Footer("Make room", MakeRoomNext, primaryText, primaryAction);
            else if (startup.OtherGB > 0)
                Footer($"Remove {startup.OtherName} ({startup.OtherGB} GB)", ShowRemoveOther, primaryText, primaryAction);
            else if (!usable || secondDiskStops || unmeasured)
                Footer(otherDrive ? "Choose another drive" : null, otherDrive ? OpenDrivePicker : (Action)null, primaryText, primaryAction);
            else if (stuck && RoomMadeHere && otherDrive && better == null)
                Footer("Choose another drive", OpenDrivePicker, primaryText, primaryAction);
            else if (target.TailFreeGB > 0 && !target.IsFreeSpace)
                Footer($"Give the free {target.TailFreeGB} GB {(AsideHere ? "back " : "")}to {(target.IsWindows ? "Windows" : target.InSentence)}", () => _ = ExpandWindowsAsync(), primaryText, primaryAction);
            else if ((stuck || target.StuckGB >= StuckWorthExplainingGB) && target.BlockerKind == "restore")
                Footer("Delete restore points", ShowDeleteRestorePoints, primaryText, primaryAction);
            else
                Footer("Windows and your files stay.", null, primaryText, primaryAction);
            OfferLeftovers();
            chooseScreen = screen;
        }

        bool roomFailed;   // Make room restarted, then couldn't finish, and its settings have gone back

        bool MovingUnfinished => RoomMadeHere && engine.RoomUnfinished;

        Task MoveFilesAgainAsync() => WorkThenChooseAsync(new[] { new[] { Run.Black("Moving files"), Run.Gray("out of the way") } },
            async () => { if (!await engine.CompleteMakeRoomAsync()) { roomFailed = true; roomLetter = null; } }, ex => ShowCouldntMakeRoom(ex));

        /// <summary>Make room has set space aside after the chosen drive, which an install there takes.</summary>
        bool AsideHere => startup.RoomAsideGB > 0 && startup.RoomAsideLetter == target.Letter && target.TailFreeGB > 0;

        /// <summary>Windows' own way first. Once that's been, hop's shrink tool.</summary>
        void MakeRoomNext()
        {
            if (RoomCanHelp) _ = ShowMakeRoomAsync();
            else _ = ShowShrinkOfflineAsync();
        }

        string RoomNeededNote()
        {
            if (!RoomCanHelp)
                return $"Windows can only release {Math.Max(0, MaxLinuxGB)} GB for Linux, because of files it can't move while it runs. For {linuxGB} GB, hop can shrink {target.InSentence} from outside Windows, with one restart.";
            string now = MaxLinuxGB >= MinLinuxGB ? $"Windows can release {MaxLinuxGB} GB for Linux now." : "Windows can't release enough for Linux yet.";
            string how = target.IsWindows ? "with one restart" : "which can take 15 minutes or more";
            return $"{now} For {linuxGB} GB, Make room first moves what's in the way, {how}, and sets the space aside. Your files aren't touched.";
        }

        /// <summary>What still stops Windows releasing more, once Make room has been, in plain words.</summary>
        string StuckReason()
        {
            if (MovingUnfinished) return "Windows stopped before it finished moving files. Moving them again may free more.";
            if (target.BlockerKind == "restore") return $"Restore points on {target.InSentence} are in the way.";
            if (target.BlockerKind == "file" && target.ShrinkBlocker != null)
                return $"hop couldn't move {target.Letter}:{target.ShrinkBlocker}, near the end of the drive. If a game or app uses it, close that or move it to another drive, then try again.";
            if (target.BlockerKind == "ntfs") return "Windows' own file system data, near the end of the drive, is in the way, and Windows can't move it.";
            return target.ShrinkBlocker != null ? $"{target.ShrinkBlocker} is in the way." : "Something Windows can't move is in the way.";
        }

        string StuckNote(DriveChoice better)
        {
            int release = Math.Max(0, target.UsableGB);
            if (roomFailed)
                return "Make room couldn't move files after the restart, and hop put your settings back. You can try it again.";
            if (MovingUnfinished)
                return $"Windows stopped before it finished moving files, so hop can use {release} GB for now. Moving them again may free more.";
            if (!RoomMadeHere)
                return better == null
                    ? $"{target.Title} has room, but Windows can't release it yet. hop can try to clear what's in the way."
                    : $"{target.Title} has room, but Windows can't release it yet. Make room tries to clear what's in the way, or use {better.InSentence}, which has {(better.Estimated ? "about " : "")}{better.UsableGB} GB to spare.";
            if (target.BlockerKind == "restore")
                return $"hop can use {release} GB. Restore points on {target.InSentence} are stopping Windows releasing more.";
            if (target.BlockerKind == "file" && target.ShrinkBlocker != null)
                return $"hop can use {release} GB. It couldn't move {target.Letter}:{target.ShrinkBlocker}, which is near the end of the drive. If a game or app uses it, close that or move it to another drive, then click Make room again.";
            string blocker = target.BlockerKind == "ntfs" ? "Windows' own file system data, near the end of the drive," : target.ShrinkBlocker ?? "Something on the drive";
            string bitLocker = target.IsWindows && startup.BitLockerOn ? " BitLocker is on for this drive." : "";
            string instead = MaxLinuxGB >= MinLinuxGB ? "" : startup.Drives.Any(d => d.Id != target.Id) ? " Choose another drive." : " Windows can't shrink it past that, so Linux needs a second disk.";
            return $"hop made what room it could, and can use {release} GB. {blocker} limits the rest.{instead}{bitLocker}";
        }

        // --- Choosing a drive -------------------------------------------------------------

        void OpenDrivePicker()
        {
            if (busy) return;
            var rows = startup.Drives;
            if (rows.Count == 0) return;
            var items = rows.Select(d => new PickerItem
            {
                Name = d.Title,
                Note = d.Blocker != null ? (d.Kind == "disk" ? "Can't be used" : $"{d.DiskName} · Can't be used")
                    : $"{d.DiskName} · {(d.Estimated ? "about " : "")}{d.UsableGB} GB to spare",
                Dimmed = d.Blocker != null,
            }).ToList();
            // After every drive, and never chosen by itself: it's on a screen of its own from here.
            if (FullDiskOffered) items.Add(new PickerItem { Name = "Replace Windows", Note = "Erases the whole disk" });
            var downloads = isoPath == null ? startup.DownloadDrives.Where(d => d.FreeGB > IsoDownloadGB).ToList() : new List<DownloadDrive>();
            var spot = DownloadSpot;
            string footer = downloads.Count > 1 && spot != null ? $"Save the download on drive {spot.Letter}:…" : null;
            var picker = new ListPicker(items, rows.FindIndex(d => d.Id == target.Id), footer, 460);
            picker.Picked += i =>
            {
                if (i < rows.Count) _ = UseDriveAsync(rows[i]);
                else _ = ReplaceWindowsAsync();
            };
            picker.FooterClicked += () => OpenDownloadPicker(downloads);
            var anchor = sentence.PickerScreenBounds(1);
            picker.Show(new Point(anchor.Left - S(13), anchor.Bottom + S(8)));
        }

        void OpenDownloadPicker(List<DownloadDrive> downloads)
        {
            var items = downloads.Select(d => new PickerItem
            {
                Name = $"Drive {d.Letter}:",
                Note = (d.IsDefault ? "Your Downloads folder · " : "") + $"{d.FreeGB} GB free",
            }).ToList();
            var picker = new ListPicker(items, downloads.FindIndex(d => d.Letter == DownloadSpot?.Letter), null, 400);
            picker.Picked += i =>
            {
                pickedDownload = downloads[i].Letter;
                ShowChoose();
            };
            var anchor = sentence.PickerScreenBounds(1);
            picker.Show(new Point(anchor.Left - S(13), anchor.Bottom + S(8)));
        }

        async Task UseDriveAsync(DriveChoice choice)
        {
            // The drive being measured behind the screen is still being measured: back to it, without asking again.
            bool beingMeasured = backgroundMeasure != null && !backgroundMeasure.IsCompleted && backgroundId == choice.Id;
            if (choice.Blocker != null || !choice.Estimated || beingMeasured)
            {
                target = choice;
                ShowChoose();
                return;
            }
            await StopBackgroundMeasureAsync();
            BeginReading(new[] { new[] { Run.Gray("Checking"), Run.Black(choice.InSentence) } }, "Asking Windows how much room it can give up. This can take a minute on a big drive.");
            try
            {
                var measured = await engine.GetDriveSpaceAsync(choice.Id);
                measureError = null;
                target = measured;
                DriveChoice.Remember(startup.Drives, target);
                EndWork();
                ShowChoose();
            }
            catch (Exception ex)
            {
                EndWork();
                // Back then says why on the drive itself, and doesn't ask again by itself.
                if (choice.Id == target.Id) measureError = Describe(ex);
                Arrange(new[] { new[] { Run.Gray("Couldn't check"), Run.Black(choice.InSentence) } }, Describe(ex), Danger, null, 0);
                Footer("Back", ShowChoose, null, null);
            }
        }

        async Task ShowTurnOffSecureBootAsync()
        {
            int held = HoldScreen();
            InstallSteps plan;
            try
            {
                await StopBackgroundMeasureAsync();
                plan = await engine.GetSecureBootStepsAsync();
            }
            catch (Exception ex)
            {
                if (ReleaseScreen(held)) ShowBlocked(Describe(ex));
                return;
            }
            if (!ReleaseScreen(held)) return;

            steps.Set(plan.Steps, plan.Notes.Skip(1).ToArray());
            Arrange(new[] { new[] { Run.Gray("Turn off"), Run.Black("Secure Boot") } },
                "It's a setting in this PC's BIOS, so hop can't change it for you. Windows and your files aren't affected.", Secondary, steps, 24);
            Footer(plan.Notes.FirstOrDefault(), null, "Restart to BIOS", () => _ = RestartToBiosAsync(), "Back", ShowChoose);
        }

        async Task ShowMakeRoomAsync()
        {
            int held = HoldScreen();
            InstallSteps plan;
            try
            {
                await StopBackgroundMeasureAsync();
                plan = await engine.GetMakeRoomStepsAsync(target.Letter, target.BlockerKind);
            }
            catch (Exception ex)
            {
                if (ReleaseScreen(held)) ShowBlocked(Describe(ex));
                return;
            }
            if (!ReleaseScreen(held)) return;

            string title = target.InSentence;
            ConfigureDrive(DriveMode.Stuck, Current);
            steps.Set(plan.Steps, plan.Notes.Skip(1).ToArray());
            Arrange(new[] { new[] { Run.Gray("Make room for"), Run.Black($"{linuxGB} GB") } },
                $"{title} has the room, but Windows can only shrink it as far as the last file it can't move. Make room moves what's in the way, then sets {linuxGB} GB aside for Linux.", Secondary, drive, 24);
            PlaceSteps(drive.Bottom + S(24));
            steps.Visible = true;
            Footer(plan.Notes.FirstOrDefault(), null, plan.Restart ? "Make room and restart" : "Make room", () => _ = MakeRoomAsync(), "Back", ShowChoose);
        }

        async Task MakeRoomAsync()
        {
            BeginWork(new[] { new[] { Run.Gray("Making"), Run.Black("room") } }, "Starting…");
            roomFailed = false;
            roomLetter = null;   // the engine puts back any earlier run before it starts
            try
            {
                // The restart is on its way, and Windows closes hop. Only another drive gets past this.
                roomWantedGB = linuxGB;
                if (await engine.StartMakeRoomAsync(target.Letter, linuxGB, RoomWantedBytes, RoomKeepFreeBytes, target.BlockerKind))
                {
                    await WaitForRoomRestartAsync();
                    return;
                }
                roomLetter = target.Letter;
            }
            catch (Exception ex)
            {
                EndWork();
                ShowCouldntMakeRoom(ex);
                return;
            }
            await ReloadThenChooseAsync();
        }

        /// <summary>The work is done, so not being able to read the PC again afterwards isn't the work failing.</summary>
        async Task ReloadThenChooseAsync()
        {
            try { await ReloadAsync(); }
            catch (Exception ex)
            {
                EndWork();
                ShowBlocked("That's done, but hop couldn't read this PC again afterwards. Open hop again. " + Describe(ex));
                return;
            }
            EndWork();
            ShowChoose();
        }

        /// <summary>Windows closes hop as it restarts. If that's cancelled, hop mustn't say "Restarting" for good.</summary>
        async Task WaitForRoomRestartAsync()
        {
            await Task.Delay(RoomRestartWaitSeconds * 1000);
            EndWork();
            ShowRoomRestartStopped(null);
        }

        void ShowRoomRestartStopped(string problem)
        {
            roomLetter = target.Letter;   // so closing hop now puts its settings back
            Arrange(new[] { new[] { Run.Gray("This PC"), Run.Black("didn't restart.") } },
                problem ?? "Something stopped Windows restarting, so hop hasn't finished making room. Save your work and restart, or go back and hop puts its settings back.",
                problem == null ? Secondary : Danger, null, 0);
            Footer("Back", () => _ = CancelRoomRestartAsync(), "Restart now", () => _ = RetryRoomRestartAsync());
        }

        async Task RetryRoomRestartAsync()
        {
            BeginWork(new[] { new[] { Run.Gray("Making"), Run.Black("room") } }, "Starting…");
            try
            {
                await engine.RestartForRoomAsync();
                await WaitForRoomRestartAsync();
            }
            catch (Exception ex)
            {
                EndWork();
                ShowRoomRestartStopped(Describe(ex));
            }
        }

        Task CancelRoomRestartAsync() => WorkThenChooseAsync(new[] { new[] { Run.Gray("Putting"), Run.Black("settings back") } },
            async () =>
            {
                await engine.RestoreRoomSettingsAsync();
                roomLetter = null;
            },
            ex => ShowRoomRestartStopped(Describe(ex)));

        // --- Shrinking from outside Windows ---------------------------------------------

        // The same as Make room's: the download stays inside the drive, so it isn't shrunk away as well.
        long ShrinkWantedBytes => RoomWantedBytes;
        long ShrinkKeepFreeBytes => RoomKeepFreeBytes;

        async Task ShowShrinkOfflineAsync()
        {
            int held = HoldScreen();
            InstallSteps plan;
            try
            {
                await StopBackgroundMeasureAsync();
                plan = await engine.GetOfflineShrinkStepsAsync(target.Letter, ShrinkWantedBytes, ShrinkKeepFreeBytes);
            }
            catch (Exception ex)
            {
                if (ReleaseScreen(held)) ShowCouldntMakeRoom(ex);
                return;
            }
            if (!ReleaseScreen(held)) return;

            ConfigureDrive(DriveMode.Stuck, Current);
            steps.Set(plan.Steps, plan.Notes.Skip(1).ToArray());
            Arrange(new[] { new[] { Run.Gray("Make room for"), Run.Black($"{linuxGB} GB") } },
                $"Windows can't move some of its own files while it runs, so it can't shrink {target.InSentence} any further. hop's shrink tool can, from outside Windows.", Secondary, drive, 24);
            PlaceSteps(drive.Bottom + S(24));
            steps.Visible = true;
            Footer(plan.Notes.FirstOrDefault(), null, "Shrink and restart", () => _ = ShrinkOfflineAsync(), "Back", ShowChoose);
        }

        async Task ShrinkOfflineAsync()
        {
            BeginWork(new[] { new[] { Run.Gray("Making"), Run.Black("room") } }, "Starting…");
            try
            {
                roomWantedGB = linuxGB;
                await engine.StartOfflineShrinkAsync(target.Letter, linuxGB, ShrinkWantedBytes, ShrinkKeepFreeBytes);
                await Task.Delay(RoomRestartWaitSeconds * 1000);
                EndWork();
                ShowShrinkWaiting(null);
            }
            catch (Exception ex)
            {
                EndWork();
                ShowCouldntMakeRoom(ex);
            }
        }

        /// <summary>The shrink tool is set up, but the PC hasn't restarted into it.</summary>
        void ShowShrinkWaiting(string problem)
        {
            Arrange(new[] { new[] { Run.Gray("This PC"), Run.Black("didn't restart.") } },
                problem ?? "hop's shrink tool is set up, and runs at the next restart. Save your work and restart, or call it off and nothing changes.",
                problem == null ? Secondary : Danger, null, 0);
            Footer("Don't shrink", () => _ = StopShrinkAsync(), "Restart now", () => _ = RestartIntoShrinkAsync());
        }

        async Task RestartIntoShrinkAsync()
        {
            BeginWork(new[] { new[] { Run.Gray("Making"), Run.Black("room") } }, "Restarting…");
            try
            {
                await StopBackgroundMeasureAsync();
                await engine.RestartIntoShrinkAsync();
                await Task.Delay(RoomRestartWaitSeconds * 1000);
                EndWork();
                ShowShrinkWaiting(null);
            }
            catch (Exception ex)
            {
                EndWork();
                ShowShrinkWaiting(Describe(ex));
            }
        }

        Task StopShrinkAsync() => WorkThenChooseAsync(new[] { new[] { Run.Gray("Calling off"), Run.Black("the shrink") } },
            async () => { await StopBackgroundMeasureAsync(); await engine.StopOfflineShrinkAsync(); }, ex => ShowShrinkWaiting(Describe(ex)));

        /// <summary>Changes something on the PC, reads it again and goes back to choosing.</summary>
        async Task WorkThenChooseAsync(Run[][] lines, Func<Task> work, Action<Exception> failed)
        {
            BeginWork(lines, "Starting…");
            try { await work(); }
            catch (Exception ex)
            {
                EndWork();
                failed(ex);
                return;
            }
            await ReloadThenChooseAsync();
        }

        void ShowCouldntMakeRoom(Exception ex)
        {
            Arrange(new[] { new[] { Run.Gray("Couldn't"), Run.Black("make room") } }, Describe(ex), Danger, null, 0);
            Footer("Back", ShowChoose, null, null);
        }

        void ShowDeleteRestorePoints()
        {
            Arrange(new[] { new[] { Run.Gray("Delete"), Run.Black("restore points?") } },
                $"They're stopping Windows releasing more of {target.InSentence}. This deletes the ones on {target.Letter}: for good, and can't be undone. Your files aren't touched, and Windows makes new ones later.",
                Secondary, null, 0);
            Footer("Back", ShowChoose, "Delete them", () => _ = DeleteRestorePointsAsync());
        }

        Task DeleteRestorePointsAsync() => WorkThenChooseAsync(new[] { new[] { Run.Gray("Making"), Run.Black("room") } },
            async () =>
            {
                await StopBackgroundMeasureAsync();
                roomWantedGB = linuxGB;
                await engine.ClearRestorePointsAsync(target.Letter, linuxGB, RoomWantedBytes, RoomKeepFreeBytes);
            }, ShowCouldntMakeRoom);

        void ConfigureDrive(DriveMode mode, Distro system)
        {
            drive.Mode = mode;
            drive.FitToMode();
            drive.InstallerGB = ExpectedInstallerGB;
            drive.ReleaseGB = Math.Max(0, target.UsableGB);
            drive.StuckFile = FileNameOf(target.ShrinkBlocker);
            drive.DiskName = target.DiskName ?? "";
            drive.DriveTitle = target.Title;
            drive.DriveLabel = target.IsWindows ? "Windows" : target.Title;
            drive.IsFreeSpace = target.IsFreeSpace;
            drive.WindowsGB = target.IsFreeSpace ? 0 : Math.Max(1, target.SizeGB);
            drive.TailFreeGB = target.TailFreeGB;
            drive.UsedGB = target.UsedGB;
            drive.SystemName = system.Name;
            drive.Brand = system.Color;
            // Replacing Windows only makes the installer. Windows stays until the Linux installer erases it.
            drive.Legend = fullDisk ? $"Installer · about {InstallerGB} GB. Windows stays until the Linux installer erases it" : null;
            drive.MinLinuxGB = fullDisk ? 0 : MinLinuxGB;
            bool striped = mode == DriveMode.Edit && (RoomCanHelp || OfflineCanHelp);
            drive.MaxLinuxGB = Math.Max(drive.MinLinuxGB, striped ? ReachLinuxGB : MaxLinuxGB);
            drive.ReleasableGB = striped ? MaxLinuxGB : int.MaxValue;
            drive.LinuxGB = fullDisk ? 0 : linuxGB;
            drive.Invalidate();
        }

        /// <summary>Said in the list, before it's chosen, when this PC would need Secure Boot off for it.</summary>
        string PickerNote(Distro d) =>
            d.Refused != null ? (d.FullDisk ? "Only to replace Windows" : "Not offered yet")
            // In place of its note, not after it: both together left no room for the name, as "Cachy…" in a real Windows 11.
            : d.SecureBootOff && startup.SecureBoot ? "Needs Secure Boot off" : d.Note;

        /// <summary>Windows names it by its whole path, which can be too long for the header.</summary>
        static string FileNameOf(string path) => string.IsNullOrEmpty(path) ? null : path.Substring(path.LastIndexOf('\\') + 1);

        void OpenPicker()
        {
            if (busy || catalog == null) return;
            // What can't be installed here reads quieter, and choosing it still says why.
            var items = catalog.Select(d => new PickerItem { Name = d.Name, Note = PickerNote(d), Logo = d.Logo, Dimmed = d.Refused != null && !d.FullDisk }).ToList();
            var picker = new ListPicker(items, catalog.IndexOf(selected), "Use an ISO file…");
            picker.Picked += i =>
            {
                selected = catalog[i];
                isoPath = null;
                ShowChoose();
            };
            picker.FooterClicked += ChooseIso;
            var anchor = sentence.PickerScreenBounds(0);
            picker.Show(new Point(anchor.Left - S(13), anchor.Bottom + S(8)));
        }

        void ChooseIso()
        {
            using (var dialog = new OpenFileDialog { Filter = "ISO files (*.iso)|*.iso", Title = "Choose a Linux ISO file" })
            {
                if (dialog.ShowDialog(this) != DialogResult.OK) return;
                isoPath = dialog.FileName;
                selected = null;
                ShowChoose();
            }
        }

        /// <summary>Anything worth checking comes first. Checked now, not at startup: the charger may have come out since.</summary>
        Task CheckThenConfirmAsync() => CheckThenAsync(target.Id, ShowConfirm);

        async Task CheckThenAsync(string place, Action next)
        {
            int held = HoldScreen();
            string[] warnings;
            try
            {
                await StopBackgroundMeasureAsync();
                warnings = await engine.GetWarningsAsync(place);
            }
            catch (Exception ex) { warnings = new[] { $"**hop couldn't finish checking this PC.** {Describe(ex)}" }; }
            if (!ReleaseScreen(held)) return;
            if (warnings.Length == 0) { next(); return; }

            steps.Set(warnings, null);
            Arrange(new[] { new[] { Run.Gray("Before you"), Run.Black("start") } },
                "hop can go ahead, but check these first.", Secondary, steps, 32);
            Footer("Back", ShowChoose, "Continue", next);
            primary.Focus();
        }

        // --- Replacing Windows ------------------------------------------------------------
        // Nothing changes on the PC until the last of these, and hop never erases anything: it
        // makes the usual installer, and the Linux installer erases the disk if told to there.

        bool FullDiskOffered => selected != null && selected.FullDisk && isoPath == null;

        /// <summary>Checks first and says plainly why not. Only reads the PC.</summary>
        async Task ReplaceWindowsAsync()
        {
            var system = Current;
            BeginReading(new[] { new[] { Run.Gray("Checking"), Run.Black("this PC") } }, "Seeing what replacing Windows would mean here.");
            FullDiskPlan plan;
            try
            {
                await StopBackgroundMeasureAsync();
                plan = await engine.GetFullDiskPlanAsync(system.Id, target.Id);
            }
            catch (Exception ex) { EndWork(); ShowCantReplaceWindows(Describe(ex)); return; }
            EndWork();

            if (plan.Blocker != null) { ShowCantReplaceWindows(plan.Blocker); return; }
            if (plan.Target.Blocker != null) { ShowCantReplaceWindows(plan.Target.Blocker); return; }
            int short_ = -MaxLinuxGBOn(plan.Target);
            if (short_ > 0) { ShowCantReplaceWindows($"Windows can't release enough space from {plan.Target.InSentence} for the installer. It needs {short_} GB more. Delete some files, or install next to Windows if you can make room."); return; }
            await CheckThenAsync(plan.Target.Id, () => ShowReplaceWarning(plan));
        }

        void ShowCantReplaceWindows(string reason)
        {
            Arrange(new[] { new[] { Run.Gray("Can't replace"), Run.Black("Windows") } }, reason, Secondary, null, 0);
            Footer("Back", ShowChoose, null, null);
        }

        string DiskOf(FullDiskPlan plan) => $"{plan.DiskName} ({plan.DiskGB} GB)";

        string StopsNote(FullDiskPlan plan) => plan.StopsStarting != null && plan.StopsStarting.Length > 0
            ? $" {string.Join(", ", plan.StopsStarting)} will stop starting too." : "";

        void ShowReplaceWarning(FullDiskPlan plan)
        {
            var system = Current;
            steps.Set(plan.Points, null);
            Arrange(new[]
            {
                new[] { Run.Gray("Replace"), Run.Black("Windows"), Run.Gray("with"), new Run { Text = system.Name, Color = Ink, Logo = LogoFor(selected) } },
            }, $"Windows and every file on {DiskOf(plan)} will be erased. They can't be recovered.{StopsNote(plan)}", Danger, steps, 24);
            Footer("Back", ShowChoose, "Continue", () => ShowReplaceConfirm(plan));
        }

        /// <summary>Typing the word is the one thing that can't happen by accident, so nothing else starts this.</summary>
        void ShowReplaceConfirm(FullDiskPlan plan)
        {
            const string word = "ERASE";
            var system = Current;
            Arrange(new[] { new[] { Run.Gray("Type"), Run.Black(word), Run.Gray("to confirm") } },
                $"hop will set up {system.Name} to erase Windows and every file on {DiskOf(plan)}. They can't be recovered.{StopsNote(plan)}", Danger, eraseWord, 28);
            eraseWord.Font = Theme.Font(15);
            eraseWord.Text = "";
            onEraseWord = () => primary.Enabled = eraseWord.Text == word;
            Footer("Back", () => ShowReplaceWarning(plan), "Prepare the installer", () =>
            {
                if (eraseWord.Text != word) return;
                fullDisk = true;
                target = plan.Target;
                _ = InstallAsync();
            }, "Cancel", ShowChoose);
            primary.Enabled = false;
            eraseWord.Focus();
        }

        /// <summary>Install asks once more, in place, before touching the disk.</summary>
        void ShowConfirm()
        {
            var system = Current;
            ConfigureDrive(DriveMode.Static, system);
            Arrange(new[]
            {
                new[] { Run.Gray("Install"), new Run { Text = system.Name, Color = Ink, Logo = LogoFor(selected) } },
                WhereLine(false, Background),
            }, ConfirmNote(), Ink, drive, 64);
            Footer("Back", ShowChoose, "Start", () => _ = InstallAsync());
            primary.Focus();
        }

        string ConfirmNote()
        {
            int installer = ExpectedInstallerGB;
            int shrink = Math.Max(0, linuxGB + installer - target.TailFreeGB);
            string title = target.InSentence;
            string keeps = target.IsFreeSpace ? "nothing on this drive shrinks" : target.IsWindows ? "Windows keeps its size" : $"{title} keeps its size";
            // Free space can't shrink anything, and the engine stops if it's too small. A download could still need more than this.
            string unless = isoPath == null && !target.IsFreeSpace ? $", unless the installer turns out bigger than {InstallerGB} GB" : "";
            string room = shrink == 0
                ? $"hop will use about {linuxGB + installer} GB of free space, so {keeps}{unless}. It copies the installer there"
                : target.TailFreeGB > 0
                    ? $"hop will use {target.TailFreeGB} GB of free space and shrink {title} by about {shrink} GB, copy the installer there"
                    : $"hop will shrink {title} by about {shrink} GB, copy the installer there";
            return room + " and add it to the startup menu. Keep the charger connected until it finishes.";
        }
    }
}
