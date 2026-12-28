using System;
using System.Threading.Tasks;
using static Hop.Theme;

namespace Hop
{
    sealed partial class MainForm
    {
        // --- Start Linux ---------------------------------------------------------------------

        /// <summary>For a PC whose startup menu has lost Linux, or that always starts Windows: one restart into Linux.</summary>
        async Task ShowStartLinuxAsync(Action goBack)
        {
            int held = HoldScreen();
            LinuxStartInfo info;
            try { info = await engine.GetLinuxStartInfoAsync(); }
            catch (Exception ex)
            {
                if (ReleaseScreen(held)) ShowNoLinuxStart(Describe(ex), goBack);
                return;
            }
            if (!ReleaseScreen(held)) return;
            if (info.Starts.Length == 0)
            {
                ShowNoLinuxStart($"hop found a Linux partition, but nothing that starts it. Its installer may have stopped before the end. If you're sure it finished, restart and tap {startup.BootKey} while the PC starts, then look for it there.", goBack);
                return;
            }

            var first = info.Starts[0];
            string text = $"This PC restarts into {first.Name} once. After that it starts the way it does now, so open hop again for another time.";
            if (!first.Listed) text = $"This PC's startup menu doesn't list {first.Name}, though it's on the disk. hop adds it back, then restarts into it once.";
            steps.Set(info.Help, null);
            Arrange(new[] { new[] { Run.Gray("Start"), Run.Black(TextKit.Ellipsize(first.Name, Theme.Font(38, true), S(380))) } },
                text + " Save your work first. If Windows opens again instead:", Secondary, steps, 24);
            if (info.Starts.Length > 1)
            {
                var second = info.Starts[1];
                // Two can have the same name, such as two versions of one system, and then the button says so.
                string label = second.Name == first.Name ? "Start the other one" : "Start " + TextKit.Ellipsize(second.Name, Theme.Font(13, true), S(140));
                Footer("Back", goBack, "Restart now", () => _ = StartLinuxAsync(first), label, () => _ = StartLinuxAsync(second));
            }
            else Footer("Back", goBack, "Restart now", () => _ = StartLinuxAsync(first));
        }

        void ShowNoLinuxStart(string why, Action goBack)
        {
            Arrange(new[] { new[] { Run.Gray("Couldn't find"), Run.Black("how Linux starts.") } }, why, Danger, null, 0);
            Footer(ReportLink, () => _ = CopyReportAsync(), "Back", goBack);
        }

        Task StartLinuxAsync(LinuxStart start) => RestartAsync(() => engine.StartLinuxAsync(start.Selection),
            $"You can also restart yourself and tap {startup.BootKey} while the PC starts, then choose {start.Name}.",
            opens: start.Name);
    }
}
