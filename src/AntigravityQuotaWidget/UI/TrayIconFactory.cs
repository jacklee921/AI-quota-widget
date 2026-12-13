using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using AntigravityQuotaWidget.Core;

namespace AntigravityQuotaWidget.UI
{
    internal static class TrayIconFactory
    {
        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        private static extern bool DestroyIcon(IntPtr handle);

        public static Icon CreateStatusIcon(QuotaHealthLevel health)
        {
            Color accent = health switch
            {
                QuotaHealthLevel.Good => Color.FromArgb(52, 211, 153),
                QuotaHealthLevel.Warning => Color.FromArgb(251, 191, 36),
                QuotaHealthLevel.Critical => Color.FromArgb(248, 113, 113),
                _ => Color.FromArgb(148, 163, 184)
            };

            using var bmp = new Bitmap(32, 32);
            using (var g = Graphics.FromImage(bmp))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.Clear(Color.Transparent);

                using var bgBrush = new SolidBrush(Color.FromArgb(245, 20, 24, 34));
                g.FillEllipse(bgBrush, 1, 1, 30, 30);

                using var ringPen = new Pen(accent, 3.0f);
                g.DrawEllipse(ringPen, 3.5f, 3.5f, 25f, 25f);

                using var coreBrush = new SolidBrush(accent);
                g.FillEllipse(coreBrush, 10, 10, 12, 12);
            }

            IntPtr hIcon = bmp.GetHicon();
            try
            {
                using var temp = Icon.FromHandle(hIcon);
                return (Icon)temp.Clone();
            }
            finally
            {
                DestroyIcon(hIcon);
            }
        }
    }
}
