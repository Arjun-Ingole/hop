using System;
using System.Threading.Tasks;
using static Hop.Theme;

namespace Hop
{
    sealed partial class MainForm
    {
        // --- What earlier systems left -------------------------------------------------------

        /// <summary>
        /// A second link on the first screen, when there's something to clear and room to say so. Startup files
        /// come first: they can stop the next install. Then starting the Linux that's here, and old downloads only take space.
        /// </summary>
        void OfferLeftovers()
        {
            if (startup.StartupToRestore != null) FooterSecondLink("Put startup files back", ShowRestoreStartup);
            else if (startup.OldStartup != null) FooterSecondLink(startup.OldStartup.Amount > 0 ? $"Clear old startup files ({startup.OldStartup.Amount:0} MB)" : "Clear old startup entries", ShowOldStartup);
            else if (startup.OtherGB > 0) FooterSecondLink("Start Linux", () => _ = ShowStartLinuxAsync(ShowChoose));
            else if (startup.OldDownloads != null) FooterSecondLink($"Delete old downloads ({startup.OldDownloads.Amount:0.#} GB)", () => ShowOldDownloads(ShowChoose));
            else return;
            // A long link beside a long button. The other link's own job can be done first, and this comes back after it.
            int end = secondary.Visible ? secondary.Left : primary.Visible ? primary.Left : ClientSize.Width - S(Gutter);
            if (stepsLink.Right > end - S(16))
            {
                stepsLink.Visible = false;
                onStepsLink = null;
            }
        }

        void ShowOldStartup()
        {
            var old = startup.OldStartup;
            if (old == null) { ShowChoose(); return; }
            steps.Set(old.Items, new[] { "hop keeps a copy of the files for 30 days, and offers to put them back if their Linux turns up." });
            Arrange(new[] { new[] { Run.Gray("Clear"), Run.Black("old startup files") } },
                "hop can't find the Linux these belong to. If it's on a drive that isn't plugged in, go back, plug it in and open hop again. If it's gone, clear them: they fill the small partition every system starts from. Windows' own files stay.",
                Secondary, steps, 24);
            Footer("Back", ShowChoose, "Clear", () => _ = ClearOldStartupAsync(old));
        }

        Task ClearOldStartupAsync(Leftover old) => WorkThenChooseAsync(
            new[] { new[] { Run.Gray("Clearing"), Run.Black("old startup files") } },
            async () => { await StopBackgroundMeasureAsync(); await engine.RemoveOldStartupAsync(old.Selection); },
            ex => ShowCouldntClear("old startup files", ex));

        void ShowRestoreStartup()
        {
            var copy = startup.StartupToRestore;
            if (copy == null) { ShowChoose(); return; }
            steps.Set(copy.Items, null);
            Arrange(new[] { new[] { Run.Gray("Put back"), Run.Black("startup files") } },
                "hop cleared these when it couldn't find the Linux they belong to. That Linux is on this PC now, and may not start without them.", Secondary, steps, 24);
            Footer("Back", ShowChoose, "Put them back", () => _ = WorkThenChooseAsync(
                new[] { new[] { Run.Gray("Putting back"), Run.Black("startup files") } },
                async () => { await StopBackgroundMeasureAsync(); await engine.RestoreOldStartupAsync(copy.Selection); },
                ShowCouldntRestore));
        }

        void ShowCouldntRestore(Exception ex)
        {
            Arrange(new[] { new[] { Run.Gray("Couldn't put back"), Run.Black("startup files") } }, Describe(ex), Danger, null, 0);
            Footer(ReportLink, () => _ = CopyReportAsync(), "Back", () => _ = LookAgainAsync());
        }

        void ShowOldDownloads(Action goBack)
        {
            var old = startup.OldDownloads;
            if (old == null) { goBack(); return; }
            steps.Set(old.Items, null);
            Arrange(new[]
            {
                new[] { Run.Gray("Delete"), Run.Black("old downloads") },
                new[] { Run.Gray("and free"), Run.Black($"{old.Amount:0.#} GB") },
            }, "hop downloaded these to install from. A Linux that's already installed doesn't need them, and hop can download them again.", Secondary, steps, 24);
            Footer("Back", goBack, "Delete", () => _ = DeleteOldDownloadsAsync(old));
        }

        Task DeleteOldDownloadsAsync(Leftover old) => WorkThenChooseAsync(
            new[] { new[] { Run.Gray("Deleting"), Run.Black("old downloads") } },
            async () => { await StopBackgroundMeasureAsync(); await engine.RemoveOldDownloadsAsync(old.Selection); },
            ex => ShowCouldntClear("old downloads", ex));

        /// <summary>Some of it may have gone, so going back reads the PC again.</summary>
        void ShowCouldntClear(string what, Exception ex)
        {
            Arrange(new[] { new[] { Run.Gray("Couldn't clear"), Run.Black(what) } }, Describe(ex), Danger, null, 0);
            Footer(ReportLink, () => _ = CopyReportAsync(), "Back", () => _ = LookAgainAsync());
        }

        Task LookAgainAsync()
        {
            BeginReading(new[] { new[] { Run.Gray("Checking"), Run.Black("this PC") } }, "Looking at the drive and the startup menu.");
            return ReloadThenChooseAsync();
        }

        // --- A startup partition marked as something else --------------------------------------

        void ShowRepairEsp(Action notNow)
        {
            Arrange(new[]
            {
                new[] { Run.Gray("Windows'"), Run.Black("startup partition") },
                new[] { Run.Gray("needs a repair.") },
            }, "It's marked as the wrong kind of partition, which a Linux installer or a partition tool can do. Windows still starts, but can't open it, and hop can't install without it. Repair only corrects that mark. Nothing on the partition changes.",
                Secondary, null, 0);
            Footer(ReportLink, () => _ = CopyReportAsync(), "Repair", () => _ = RepairEspAsync(), "Not now", notNow);
        }

        Task RepairEspAsync() => WorkThenChooseAsync(
            new[] { new[] { Run.Gray("Repairing"), Run.Black("the startup partition") } },
            async () => { await StopBackgroundMeasureAsync(); await engine.RepairEspAsync(); },
            ex => ShowCouldntRepairEsp(ex));

        void ShowCouldntRepairEsp(Exception ex)
        {
            Arrange(new[] { new[] { Run.Gray("The startup partition"), Run.Black("needs a look.") } }, Describe(ex), Secondary, null, 0);
            Footer(ReportLink, () => _ = CopyReportAsync(), "Back", () => _ = LookAgainAsync());
        }
    }
}
