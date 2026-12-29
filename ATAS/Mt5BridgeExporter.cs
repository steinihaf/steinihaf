// Mt5BridgeExporter - ATAS indicator that feeds AtasPinReversalEA (MetaTrader 5).
//
// It writes the last bars of the chart it sits on, INCLUDING the bar that is still forming,
// to a CSV file in MetaTrader's shared "Common\Files" folder. The file is rewritten on new
// trades (throttled), so the EA sees the forming bar's volume and delta while it builds.
//
// File layout (invariant culture, one line each, CRLF):
//   ATASBRIDGE,1,<instrument>,<tick size>,<bar seconds>,<write time, unix UTC>,<rows>
//   <bar open, unix>,<open>,<high>,<low>,<close>,<volume>,<bid>,<ask>,<delta>,<min delta>,
//       <max delta>,<lower wick volume>,<lower wick delta>,<upper wick volume>,<upper wick delta>
//   ...
//   END,<rows>
//
// History file for the Strategy Tester (optional, on by default): every FINISHED bar loaded on
// the chart, written once when the chart has loaded and extended as bars close.
//   ATASHIST,1,<instrument>,<tick size>,<bar seconds>
//   <same bar rows as above, oldest first, no trailer>
//
// "Wick" volume is the footprint volume at prices below (lower) or above (upper) the candle
// body. It needs cluster data; on bars without it the four wick columns are 0.
//
// Build: dotnet build Mt5BridgeExporter.csproj -c Release (needs ATAS and the .NET 10 SDK),
// then copy Mt5BridgeExporter.dll to Documents\ATAS\Indicators.

using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.ComponentModel.DataAnnotations;
using System.Globalization;
using System.IO;
using System.Text;
using ATAS.Indicators;

namespace SteiniHaf.AtasBridge
{
    [DisplayName("MT5 Bridge Exporter")]
    public class Mt5BridgeExporter : Indicator
    {
        private static readonly DateTime Epoch = new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Unspecified);
        private static readonly CultureInfo Inv = CultureInfo.InvariantCulture;

        // rows of bars that can no longer change, keyed by bar index
        private readonly Dictionary<int, string> _rows = new Dictionary<int, string>();
        private DateTime _lastWriteUtc = DateTime.MinValue;
        private int _lastBarWritten = -1;
        private int _historyLastBar = -1;            // newest bar already in the history file
        private DateTime _historyRetryUtc = DateTime.MinValue;

        [Display(Name = "File name", GroupName = "MT5 bridge", Order = 10,
            Description = "Must match the EA input 'Bridge file'. Use one name per instrument.")]
        public string FileName { get; set; } = "atas_bridge.csv";

        [Display(Name = "Folder (empty = MT5 Common\\Files)", GroupName = "MT5 bridge", Order = 20,
            Description = "Leave empty to write to %APPDATA%\\MetaQuotes\\Terminal\\Common\\Files.")]
        public string Folder { get; set; } = "";

        [Display(Name = "Bars to export", GroupName = "MT5 bridge", Order = 30)]
        public int BarsToExport { get; set; } = 150;

        [Display(Name = "Write interval (ms)", GroupName = "MT5 bridge", Order = 40,
            Description = "Shortest time between two writes while a bar is forming.")]
        public int WriteIntervalMs { get; set; } = 200;

        [Display(Name = "Write history file", GroupName = "Strategy Tester history", Order = 50,
            Description = "Writes every finished bar loaded on the chart, for backtests in MetaTrader. Load as many days on the chart as the test needs.")]
        public bool WriteHistory { get; set; } = true;

        [Display(Name = "History file name", GroupName = "Strategy Tester history", Order = 60,
            Description = "Must match the EA input 'History file'.")]
        public string HistoryFileName { get; set; } = "atas_history.csv";

        public Mt5BridgeExporter()
            : base(true)
        {
            DenyToChangePanel = true;
            DataSeries[0].IsHidden = true;
        }

        protected override void OnCalculate(int bar, decimal value)
        {
            if (bar == 0)
            {
                // full recalculation: history may have changed
                _rows.Clear();
                _lastBarWritten = -1;
                _historyLastBar = -1;
                _historyRetryUtc = DateTime.MinValue;
            }

            // only the newest bar triggers a write; history is picked up from there
            if (bar != CurrentBar - 1)
                return;

            var now = DateTime.UtcNow;

            // history: bars up to bar - 1 are finished; write the ones the file does not hold yet
            if (WriteHistory && bar - 1 > _historyLastBar && now >= _historyRetryUtc)
            {
                try
                {
                    WriteHistoryRows(bar - 1);
                }
                catch (IOException)
                {
                    _historyRetryUtc = now.AddSeconds(10);
                }
                catch (UnauthorizedAccessException)
                {
                    _historyRetryUtc = now.AddSeconds(10);
                }
            }

            var newBar = bar != _lastBarWritten;
            if (!newBar && (now - _lastWriteUtc).TotalMilliseconds < Math.Max(20, WriteIntervalMs))
                return;

            try
            {
                Write(bar, now);
                _lastWriteUtc = now;
                _lastBarWritten = bar;
            }
            catch (IOException)
            {
                // the EA is reading the file right now; the next trade writes again
            }
            catch (UnauthorizedAccessException)
            {
            }
        }

        private void Write(int lastBar, DateTime nowUtc)
        {
            var first = Math.Max(0, lastBar - Math.Max(2, BarsToExport) + 1);
            var count = lastBar - first + 1;

            var sb = new StringBuilder(count * 96 + 128);
            sb.Append("ATASBRIDGE,1,")
              .Append(Clean(InstrumentInfo?.Instrument)).Append(',')
              .Append(Num(InstrumentInfo?.TickSize ?? 0m)).Append(',')
              .Append(BarSeconds(first, lastBar).ToString(Inv)).Append(',')
              .Append(Unix(nowUtc).ToString(Inv)).Append(',')
              .Append(count.ToString(Inv)).Append("\r\n");

            for (var bar = first; bar <= lastBar; bar++)
            {
                // the two newest bars are rebuilt on every write: the forming one changes with each
                // trade and the one before it may still receive its last trades
                if (bar >= lastBar - 1 || !_rows.TryGetValue(bar, out var row))
                {
                    row = BuildRow(bar);
                    if (bar < lastBar - 1)
                        _rows[bar] = row;
                }
                sb.Append(row).Append("\r\n");
            }
            sb.Append("END,").Append(count.ToString(Inv)).Append("\r\n");

            var path = Path.Combine(ResolveFolder(), string.IsNullOrWhiteSpace(FileName) ? "atas_bridge.csv" : FileName.Trim());
            var bytes = Encoding.ASCII.GetBytes(sb.ToString());
            // FileShare.ReadWrite lets MetaTrader keep reading; the END line tells it when a file is whole
            using (var fs = new FileStream(path, FileMode.Create, FileAccess.Write, FileShare.ReadWrite))
            {
                fs.Write(bytes, 0, bytes.Length);
            }

            // keep the cache from growing on charts that run for days
            if (_rows.Count > BarsToExport * 4 + 64)
            {
                var stale = new List<int>();
                foreach (var key in _rows.Keys)
                    if (key < first)
                        stale.Add(key);
                foreach (var key in stale)
                    _rows.Remove(key);
            }
        }

        // Creates the history file on the first call after a (re)calculation and appends afterwards.
        private void WriteHistoryRows(int lastClosed)
        {
            var create = _historyLastBar < 0;
            var first = _historyLastBar + 1;
            var name = string.IsNullOrWhiteSpace(HistoryFileName) ? "atas_history.csv" : HistoryFileName.Trim();
            var path = Path.Combine(ResolveFolder(), name);

            using (var fs = new FileStream(path, create ? FileMode.Create : FileMode.Append, FileAccess.Write, FileShare.ReadWrite))
            using (var w = new StreamWriter(fs, Encoding.ASCII, 1 << 16))
            {
                if (create)
                {
                    w.Write("ATASHIST,1,");
                    w.Write(Clean(InstrumentInfo?.Instrument));
                    w.Write(',');
                    w.Write(Num(InstrumentInfo?.TickSize ?? 0m));
                    w.Write(',');
                    w.Write(BarSeconds(0, lastClosed).ToString(Inv));
                    w.Write("\r\n");
                }
                for (var bar = first; bar <= lastClosed; bar++)
                {
                    w.Write(BuildRow(bar));
                    w.Write("\r\n");
                }
            }
            _historyLastBar = lastClosed;
        }

        private string BuildRow(int bar)
        {
            var c = GetCandle(bar);
            var bodyLow = Math.Min(c.Open, c.Close);
            var bodyHigh = Math.Max(c.Open, c.Close);

            decimal lowVol = 0m, lowDelta = 0m, upVol = 0m, upDelta = 0m;
            var levels = c.GetAllPriceLevels();
            if (levels != null)
            {
                foreach (var level in levels)
                {
                    if (level.Price < bodyLow)
                    {
                        lowVol += level.Volume;
                        lowDelta += level.Ask - level.Bid;
                    }
                    else if (level.Price > bodyHigh)
                    {
                        upVol += level.Volume;
                        upDelta += level.Ask - level.Bid;
                    }
                }
            }

            return string.Join(",",
                Unix(c.Time).ToString(Inv),
                Num(c.Open), Num(c.High), Num(c.Low), Num(c.Close),
                Num(c.Volume), Num(c.Bid), Num(c.Ask), Num(c.Delta),
                Num(c.MinDelta), Num(c.MaxDelta),
                Num(lowVol), Num(lowDelta), Num(upVol), Num(upDelta));
        }

        // Bar duration = the shortest gap between consecutive bar opens (session gaps are longer,
        // never shorter). Returns 0 on charts with fewer than two bars.
        private int BarSeconds(int first, int last)
        {
            var best = 0L;
            var from = Math.Max(first + 1, last - 60);
            for (var bar = from; bar <= last; bar++)
            {
                var gap = Unix(GetCandle(bar).Time) - Unix(GetCandle(bar - 1).Time);
                if (gap > 0 && (best == 0 || gap < best))
                    best = gap;
            }
            return (int)best;
        }

        private string ResolveFolder()
        {
            var folder = string.IsNullOrWhiteSpace(Folder)
                ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
                    "MetaQuotes", "Terminal", "Common", "Files")
                : Folder.Trim();
            Directory.CreateDirectory(folder);
            return folder;
        }

        private static long Unix(DateTime t)
        {
            return (long)Math.Floor((t - Epoch).TotalSeconds);
        }

        private static string Num(decimal v)
        {
            return v.ToString(Inv);
        }

        private static string Clean(string s)
        {
            return string.IsNullOrEmpty(s) ? "?" : s.Replace(',', ' ').Replace('\r', ' ').Replace('\n', ' ');
        }
    }
}
