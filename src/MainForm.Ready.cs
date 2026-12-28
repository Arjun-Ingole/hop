using System;
using System.Collections.Generic;
using System.Drawing;
using System.Linq;
using System.Threading.Tasks;
using System.Windows.Forms;
using static Hop.Theme;

namespace Hop
{
    sealed partial class MainForm
    {
        // --- Ready ---------------------------------------------------------------------------

        async Task ShowReadyAsync()
        {
            if (startup.CameBack) { await ShowCameBackAsync(); return; }

            int held = HoldScreen();
            InstallSteps installSteps;
            try { installSteps = await engine.GetStepsAsync(); }
            catch (Exception ex)
            {
                if (ReleaseScreen(held)) ShowBlocked(Describe(ex));
                return;
            }
            if (!ReleaseScreen(held)) return;

            steps.Set(installSteps.Steps, installSteps.Notes);
            Arrange(new[]
            {
                new[] { new Run { Text = prepared.Name, Color = Ink, Logo = Logo(prepared.Logo) }, Run.Gray("is ready.") },
            }, installSteps.FullDisk
                ? "Nothing has been erased yet. Restart to open its installer, which erases the disk when you choose that. Until then, Undo changes removes what hop added."
                : "Restart to open its installer. These are the choices to make there.", Secondary, steps, installSteps.Notes.Length > 1 ? 24 : 40);
            Footer("Undo changes", () => ShowUndo(() => _ = ShowReadyAsync()), "Restart now", () => _ = RestartIntoInstallerAsync(),
                "Later", Close, Secondary);
            // This screen goes with the restart, just when the steps are needed.
            FooterSecondLink("Copy steps", () => CopySteps(prepared.Name, installSteps));
        }

        /// <summary>The steps as plain text, for a phone or a note. The installer partition has them too, in HOP-STEPS.txt.</summary>
        void CopySteps(string name, InstallSteps installSteps)
        {
            int shown = screen;
            var lines = new List<string> { $"Installing {name} with hop", "" };
            for (int i = 0; i < installSteps.Steps.Length; i++) lines.Add($"{i + 1}. {installSteps.Steps[i].Replace("**", "")}");
            if (installSteps.Notes.Length > 0) lines.Add("");
            lines.AddRange(installSteps.Notes.Where(n => !string.IsNullOrEmpty(n)).Select(n => n.Replace("**", "")));
            string said;
            try
            {
                Clipboard.SetText(string.Join(Environment.NewLine, lines));
                said = "Copied. Also in HOP-STEPS.txt.";
            }
            catch { said = "Couldn't reach the clipboard."; }
            if (shown == screen) FooterSecondLink(said, null);
        }

        /// <summary>hop restarted the PC for the installer, and here is Windows again.</summary>
        async Task ShowCameBackAsync()
        {
            int held = HoldScreen();
            InstallSteps help;
            try { help = await engine.GetReturnedHelpAsync(); }
            catch (Exception ex)
            {
                if (ReleaseScreen(held)) ShowBlocked(Describe(ex));
                return;
            }
            if (!ReleaseScreen(held)) return;

            steps.Set(help.Steps, help.Notes);
            Arrange(new[]
            {
                new[] { new Run { Text = prepared.Name, Color = Ink, Logo = Logo(prepared.Logo) }, Run.Gray("isn't installed yet.") },
            }, "The PC is back in Windows, and your setup is still here. If the installer opened and you left it, click Try again. If it didn't open:", Secondary, steps, 32);
            if (help.CanPutFirst)
                Footer("Undo changes", () => ShowUndo(() => _ = ShowReadyAsync()), "Try again", () => _ = RestartIntoInstallerAsync(),
                    "Try another way", () => _ = RestartIntoInstallerFirstAsync(), Secondary);
            else
                Footer("Undo changes", () => ShowUndo(() => _ = ShowReadyAsync()), "Try again", () => _ = RestartIntoInstallerAsync(),
                    "Open BIOS", () => _ = RestartIntoBiosAsync(), Secondary);
        }

        Task RestartIntoInstallerAsync() => RestartAsync(engine.RestartIntoInstallerAsync,
            $"You can also restart yourself and tap {startup.BootKey} while the PC starts, then choose the installer.");

        Task RestartIntoInstallerFirstAsync() => RestartAsync(engine.RestartIntoInstallerFirstAsync,
            $"You can also restart yourself and tap {startup.BootKey} while the PC starts, then choose the installer.");

        Task RestartToBiosAsync() => RestartAsync(engine.RestartToBiosAsync, "Restart yourself and tap Delete, F2 or F10 while the PC starts.", setsNextStart: false);

        Task RestartIntoBiosAsync() => RestartAsync(engine.RestartIntoFirmwareAsync, "Restart yourself and tap Delete, F2 or F10 while the PC starts.");

        /// <summary>Windows closes hop as it restarts. If that's cancelled, the buttons have to come back.</summary>
        async Task RestartAsync(Func<Task> restart, string doItYourself, bool setsNextStart = true, string opens = "the installer")
        {
            int shown = screen;
            primary.Enabled = secondary.Enabled = footerLink.Enabled = false;
            string problem;
            try
            {
                await restart();
                await Task.Delay(RoomRestartWaitSeconds * 1000);
                problem = "This PC didn't restart. Something stopped Windows restarting. Save your work and try again.";
                // What hop set for the next start is still set, whoever restarts the PC next.
                if (setsNextStart) problem += $" Until then, the next restart opens {opens}, whenever it happens.";
            }
            catch (Exception ex) { problem = Describe(ex); }
            if (shown != screen) return;
            SayAboveSteps(problem + " " + doItYourself, Danger);
            primary.Enabled = secondary.Enabled = footerLink.Enabled = true;
        }

        /// <summary>A longer note than the screen started with mustn't run into the list under it.</summary>
        void SayAboveSteps(string text, Color color)
        {
            note.Set(text, color);
            if (steps.Visible) PlaceSteps(Math.Max(steps.Top, note.Bottom + S(12)));
        }

        // --- Installed -------------------------------------------------------------------------

        /// <summary>Linux went in from the installer, which is now only taking up space.</summary>
        void ShowInstalled()
        {
            Arrange(new[]
            {
                new[] { new Run { Text = prepared.Name, Color = Ink, Logo = Logo(prepared.Logo) }, Run.Gray("is installed.") },
            }, "hop's installer is still on the disk and isn't needed any more. Remove it to free its space. Linux and Windows stay. If you choose Later, open hop again to remove it.", Secondary, null, 0);
            Footer("Start Linux", () => _ = ShowStartLinuxAsync(ShowInstalled), "Remove the installer", () => RemoveChanges(true), "Later", Close);
        }

        /// <summary>A partition can come from an install that failed, and a good install can lose its startup entry, so hop doesn't guess.</summary>
        void ShowUnsure()
        {
            Arrange(new[]
            {
                new[] { new Run { Text = prepared.Name, Color = Ink, Logo = Logo(prepared.Logo) }, Run.Gray("may not be finished.") },
            }, "hop found a new Linux partition, but no startup entry for it. Some PCs drop it. If the installer finished, choose Start Linux to open it, or Remove the installer. If it didn't finish, click Try again.", Secondary, null, 0);
            Footer("Undo changes", () => ShowUndo(ShowUnsure), "Try again", () => _ = RestartIntoInstallerAsync(), "Remove the installer", () => RemoveChanges(true), Secondary);
            FooterSecondLink("Start Linux", () => _ = ShowStartLinuxAsync(ShowUnsure));
        }

        // --- Undo ----------------------------------------------------------------------------

        void ShowUndo(Action goBack)
        {
            removeAll.Selected = removeInstaller.Selected = false;
            removeAll.Enabled = removeInstaller.Enabled = true;
            Arrange(new[] { new[] { Run.Gray("Remove"), Run.Black("hop's changes") } },
                "Choose what's true for this PC.", Secondary, removeAll, 32);
            Footer("Back", goBack, "Remove", null);
        }

        void PickUndo(OptionRow row)
        {
            removeAll.Selected = row == removeAll;
            removeInstaller.Selected = row == removeInstaller;
            bool installerOnly = row == removeInstaller;
            primary.Enabled = true;
            onPrimary = () => RemoveChanges(installerOnly);
        }

        /// <summary>Measures the drive the space came from now and afterwards, because hop forgets which one it was.</summary>
        void RemoveChanges(bool installerOnly) => _ = RemoveChangesAsync(installerOnly);

        async Task RemoveChangesAsync(bool installerOnly)
        {
            string letter = startup.StateLetter, iso = startup.IsoPath;
            // Nothing on this screen can start it a second time while the drive is measured.
            int held = HoldScreen();
            long? before = await engine.GetDriveBytesAsync(letter);
            if (held != screen) return;
            await CleanupAsync(installerOnly, () => _ = ShowRemovedAsync(installerOnly, letter, before, iso));
        }

        /// <summary>Says what actually happened: the drive may have grown, or the space may just be free.</summary>
        async Task ShowRemovedAsync(bool installerOnly, string letter, long? before, string iso)
        {
            long? after = await engine.GetDriveBytesAsync(letter);
            long grew = before != null && after != null ? (after.Value - before.Value) / (1024L * 1024 * 1024) : 0;
            string result = grew > 0 ? $"Drive {letter}: is {grew} GB bigger."
                : engine.SpaceNote != null ? engine.SpaceNote
                : installerOnly ? "The space it used is free, but Windows can't reach it from here."
                : "The space it used is free on this disk.";
            // hop only offers to delete what it downloaded. Someone's own ISO is theirs.
            var downloads = startup.OldDownloads;
            if (downloads != null) result += $" What hop downloaded still takes {downloads.Amount:0.#} GB.";
            else if (!string.IsNullOrEmpty(iso) && System.IO.File.Exists(iso)) result += $" Your ISO is still at {iso}.";
            var title = engine.KeptForLinux ? new[] { Run.Black("Linux is set up.") } : new[] { Run.Black("Changes removed.") };
            Arrange(new[] { title }, result, Secondary, null, 0);
            if (downloads != null) Footer("Start over", ShowChoose, "Delete downloads", () => ShowOldDownloads(() => _ = ShowRemovedAsync(installerOnly, letter, before, iso)), "Close", Close);
            else Footer("Start over", ShowChoose, "Close", Close);
            // The first thing to do with a Linux that's set up, and on some PCs the only way in.
            if (engine.KeptForLinux && startup.OtherGB > 0) FooterSecondLink("Start Linux", () => _ = ShowStartLinuxAsync(ShowChoose));
        }

        void ShowBlocked(string message)
        {
            Arrange(new[] { new[] { Run.Black("hop can't continue.") } }, message, Secondary, null, 0);
            if (engine != null) Footer(ReportLink, () => _ = CopyReportAsync(), "Close", Close);
            else Footer(null, null, "Close", Close);
        }

        const string ReportLink = "Report this on GitHub";
        const string NewIssueUrl = "https://github.com/Arjun-Ingole/hop/issues/new?template=bug_report.yml";

        /// <summary>The PC, the disk layout, the startup menu and the log, ready to paste into an issue. Nothing is sent: the person pastes it, and can read it first.</summary>
        async Task CopyReportAsync()
        {
            int shown = screen;
            footerLink.Set("Copying…", false, Tertiary, false);
            onLink = null;
            string report;
            try
            {
                await StopBackgroundMeasureAsync();
                report = await engine.GetReportAsync();
            }
            catch (Exception ex) { report = Describe(ex); }
            try
            {
                Clipboard.SetText(report);
                bool opened = OpenNewIssue();
                if (shown == screen) footerLink.Set(opened ? "Copied. Paste it into the page that opened." : "Copied. Paste it into a GitHub issue.", false, Tertiary, false);
            }
            catch
            {
                if (shown == screen) footerLink.Set("Couldn't reach the clipboard.", false, Tertiary, false);
            }
        }

        /// <summary>Through Explorer, so the browser doesn't run as administrator like hop.</summary>
        static bool OpenNewIssue()
        {
            try
            {
                string explorer = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe");
                System.Diagnostics.Process.Start(explorer, NewIssueUrl);
                return true;
            }
            catch (Exception) { return false; }
        }
    }
}
