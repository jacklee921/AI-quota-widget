using System;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using AntigravityQuotaWidget.Core;
using AntigravityQuotaWidget.Services;
using AntigravityQuotaWidget.UI;
using Microsoft.Win32;
using Drawing = System.Drawing;
using Forms = System.Windows.Forms;

namespace AntigravityQuotaWidget
{
    public partial class MainWindow : Window
    {
        private const int GwlExStyle = -20;
        private const int WsExToolWindow = 0x00000080;
        private const double ShadowMargin = 14.0;
        private const double CardGap = 9.0;
        private const double DragThreshold = 4.0;

        private static readonly SolidColorBrush BrushHitBridge = CreateFrozenBrush(1, 0, 0, 0);
        private static readonly SolidColorBrush BrushPinActiveBg = CreateFrozenBrush(48, 52, 211, 153);

        private readonly AgyUsageClient _usageClient = new();
        private readonly CodexUsageClient _codexClient = new();
        private readonly QuotaSource _antigravity = new(codex: false);
        private readonly QuotaSource _chatgpt = new(codex: true);
        private readonly WidgetSettings _settings;
        private readonly DispatcherTimer _pollTimer;
        private readonly DispatcherTimer _countdownTimer;
        private readonly DispatcherTimer _hoverExpandTimer;
        private readonly DispatcherTimer _hoverCollapseTimer;
        private readonly CancellationTokenSource _lifetimeCts = new();

        private Forms.NotifyIcon? _trayIcon;
        private Drawing.Icon? _currentTrayDrawingIcon;
        private bool _isRefreshing;

        private bool _isExpanded;
        private bool _isPinnedExpanded;
        private bool _isMouseDownOnPill;
        private bool _isDragging;
        private Point _dragStartScreenDip;
        private double _windowStartLeft;
        private double _windowStartTop;

        // Window.Left / Window.Top when in collapsed pill state.
        private double _pillLeft;
        private double _pillTop;

        [StructLayout(LayoutKind.Sequential)]
        private struct Win32Point
        {
            public int X;
            public int Y;
        }

        [DllImport("user32.dll")]
        private static extern bool GetCursorPos(out Win32Point lpPoint);

        [DllImport("user32.dll")]
        private static extern int GetWindowLong(IntPtr hWnd, int nIndex);

        [DllImport("user32.dll")]
        private static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);

        public MainWindow()
        {
            InitializeComponent();

            _settings = SettingsStore.Load();
            Topmost = _settings.AlwaysOnTop;
            Opacity = _settings.Opacity;

            _pollTimer = new DispatcherTimer
            {
                Interval = TimeSpan.FromSeconds(_settings.RefreshIntervalSeconds)
            };
            _pollTimer.Tick += async (_, _) => await RefreshQuotaAsync();

            _countdownTimer = new DispatcherTimer
            {
                Interval = TimeSpan.FromSeconds(30)
            };
            _countdownTimer.Tick += (_, _) =>
            {
                if (_isExpanded) RenderQuotas();
            };

            _hoverExpandTimer = new DispatcherTimer
            {
                Interval = TimeSpan.FromMilliseconds(360)
            };
            _hoverExpandTimer.Tick += (_, _) =>
            {
                _hoverExpandTimer.Stop();
                if (!_isExpanded && !_isDragging && IsMouseOver)
                {
                    Expand(pinned: false);
                }
            };

            _hoverCollapseTimer = new DispatcherTimer
            {
                Interval = TimeSpan.FromMilliseconds(300)
            };
            _hoverCollapseTimer.Tick += (_, _) =>
            {
                _hoverCollapseTimer.Stop();
                if (_isExpanded && !_isPinnedExpanded && !_isDragging && !RootGrid.IsMouseOver)
                {
                    Collapse();
                }
            };

            SourceInitialized += MainWindow_SourceInitialized;
            Loaded += MainWindow_Loaded;
            SystemEvents.PowerModeChanged += SystemEvents_PowerModeChanged;
        }

        private void MainWindow_SourceInitialized(object? sender, EventArgs e)
        {
            var hwnd = new WindowInteropHelper(this).Handle;
            int exStyle = GetWindowLong(hwnd, GwlExStyle);
            SetWindowLong(hwnd, GwlExStyle, exStyle | WsExToolWindow);
        }

        private async void MainWindow_Loaded(object sender, RoutedEventArgs e)
        {
            InitializeTrayIcon();
            RenderQuotas();
            InitializePosition();

            _pollTimer.Start();
            _countdownTimer.Start();

            await RefreshQuotaAsync();
        }

        protected override void OnClosed(EventArgs e)
        {
            SystemEvents.PowerModeChanged -= SystemEvents_PowerModeChanged;
            _pollTimer.Stop();
            _countdownTimer.Stop();
            _hoverExpandTimer.Stop();
            _hoverCollapseTimer.Stop();
            _lifetimeCts.Cancel();
            _lifetimeCts.Dispose();

            if (_trayIcon != null)
            {
                _trayIcon.Visible = false;
                _trayIcon.Dispose();
                _trayIcon = null;
            }

            _currentTrayDrawingIcon?.Dispose();
            _currentTrayDrawingIcon = null;

            base.OnClosed(e);
        }

        private void InitializePosition()
        {
            UpdateLayout();
            var workArea = SystemParameters.WorkArea;

            if (_settings.PillLeft.HasValue && _settings.PillTop.HasValue)
            {
                _pillLeft = _settings.PillLeft.Value;
                _pillTop = _settings.PillTop.Value;
            }
            else
            {
                double pillWinWidth = PillBorder.Width + 2 * ShadowMargin;
                _pillLeft = workArea.Right - pillWinWidth - 18;
                _pillTop = workArea.Top + 18;
            }

            ClampPillToScreen();
            Left = _pillLeft;
            Top = _pillTop;
        }

        private void ResetPosition()
        {
            if (_isExpanded)
            {
                Collapse();
            }

            var workArea = SystemParameters.WorkArea;
            double pillWinWidth = PillBorder.Width + 2 * ShadowMargin;
            _pillLeft = workArea.Right - pillWinWidth - 18;
            _pillTop = workArea.Top + 18;
            Left = _pillLeft;
            Top = _pillTop;
            SaveSettings();
        }

        private async Task RefreshQuotaAsync()
        {
            if (_isRefreshing || _lifetimeCts.IsCancellationRequested) return;
            _isRefreshing = true;
            RefreshButton.IsEnabled = false;
            UpdateRefreshStatus();
            try
            {
                await Task.WhenAll(
                    RefreshSourceAsync(_antigravity, _usageClient.FetchAsync),
                    RefreshSourceAsync(_chatgpt, _codexClient.FetchAsync));
            }
            finally
            {
                _isRefreshing = false;
                RefreshButton.IsEnabled = true;
                UpdateRefreshStatus();
            }
        }

        private async Task RefreshSourceAsync(QuotaSource source, Func<CancellationToken, Task<QuotaParseResult?>> fetch)
        {
            QuotaParseResult? result;
            try
            {
                result = await fetch(_lifetimeCts.Token);
            }
            catch (OperationCanceledException) when (_lifetimeCts.IsCancellationRequested)
            {
                return;
            }
            catch (Exception)
            {
                result = QuotaParseResult.Fail("查询失败，请检查网络与登录状态");
            }

            if (result == null || _lifetimeCts.IsCancellationRequested) return;
            source.Apply(result);
            RenderQuotas();
        }

        private void RenderQuotas()
        {
            var now = DateTimeOffset.UtcNow;
            var agy = _antigravity.ForDisplay(now);
            var codex = _chatgpt.ForDisplay(now);
            AgyPill.Content = AgyDetails.Content = agy;
            CodexPill.Content = CodexDetails.Content = codex;
            UpdateTrayIconVisual(agy, codex);
            if (_isExpanded && !_isDragging) RepositionForCurrentExpansion();
        }

        private void UpdateRefreshStatus()
        {
            RefreshStatus.Text = _isRefreshing ? "正在刷新…" : $"每 {_settings.RefreshIntervalSeconds / 60} 分钟刷新";
        }

        private void Expand(bool pinned)
        {
            _hoverExpandTimer.Stop();
            _hoverCollapseTimer.Stop();

            _isExpanded = true;
            _isPinnedExpanded = pinned;
            RootGrid.Background = BrushHitBridge;
            DetailCardBorder.Visibility = Visibility.Visible;

            UpdatePinVisual();
            RenderQuotas();
        }

        private void Collapse()
        {
            _hoverExpandTimer.Stop();
            _hoverCollapseTimer.Stop();

            _isExpanded = false;
            _isPinnedExpanded = false;

            DetailCardBorder.Visibility = Visibility.Collapsed;
            RootGrid.Background = Brushes.Transparent;
            Grid.SetRow(PillBorder, 0);
            Grid.SetRow(DetailCardBorder, 1);
            PillBorder.HorizontalAlignment = HorizontalAlignment.Left;

            Left = _pillLeft;
            Top = _pillTop;

            UpdatePinVisual();
        }

        private void RepositionForCurrentExpansion()
        {
            if (!_isExpanded)
            {
                return;
            }

            var workArea = GetWorkAreaForPoint(_pillLeft + ShadowMargin, _pillTop + ShadowMargin);

            // The pill stays under the cursor even when both sides have limited space.
            // Clip only the scrollable card, never move the anchor to fit the details.
            var top = _pillTop + ShadowMargin;
            var left = _pillLeft + ShadowMargin;
            var above = top - workArea.Top - CardGap;
            var below = workArea.Bottom - top - PillBorder.Height - CardGap;
            DetailCardBorder.MaxHeight = Math.Max(1, Math.Max(above, below));
            DetailCardBorder.Measure(new Size(DetailCardBorder.Width, double.PositiveInfinity));
            var expandUp = DetailCardBorder.DesiredSize.Height - CardGap > below && above > below;
            var expandLeft = left + DetailCardBorder.Width > workArea.Right;

            Grid.SetRow(DetailCardBorder, expandUp ? 0 : 1);
            Grid.SetRow(PillBorder, expandUp ? 1 : 0);
            DetailCardBorder.Margin = expandUp
                ? new Thickness(0, 0, 0, CardGap)
                : new Thickness(0, CardGap, 0, 0);
            PillBorder.HorizontalAlignment = expandLeft ? HorizontalAlignment.Right : HorizontalAlignment.Left;
            UpdateLayout();

            Left = expandLeft ? _pillLeft - (DetailCardBorder.ActualWidth - PillBorder.ActualWidth) : _pillLeft;
            Top = expandUp ? _pillTop - DetailCardBorder.ActualHeight - CardGap : _pillTop;
        }

        private void UpdatePinVisual()
        {
            PinButton.Background = _isPinnedExpanded ? BrushPinActiveBg : Brushes.Transparent;
            PinButton.ToolTip = _isPinnedExpanded ? "取消固定（移出自动收起）" : "固定展开";
        }

        #region Mouse, Drag & Hover Handling

        private void PillBorder_MouseEnter(object sender, MouseEventArgs e)
        {
            _hoverCollapseTimer.Stop();
            if (!_isExpanded && !_isDragging)
            {
                _hoverExpandTimer.Start();
            }
        }

        private void RootGrid_MouseEnter(object sender, MouseEventArgs e)
        {
            _hoverCollapseTimer.Stop();
        }

        private void RootGrid_MouseLeave(object sender, MouseEventArgs e)
        {
            _hoverExpandTimer.Stop();
            if (_isExpanded && !_isPinnedExpanded && !_isDragging)
            {
                _hoverCollapseTimer.Start();
            }
        }

        private void PillBorder_MouseLeftButtonDown(object sender, MouseButtonEventArgs e)
        {
            _isMouseDownOnPill = true;
            _isDragging = false;
            _dragStartScreenDip = GetCursorPositionDip();
            _windowStartLeft = Left;
            _windowStartTop = Top;
            PillBorder.CaptureMouse();
            e.Handled = true;
        }

        private void PillBorder_MouseMove(object sender, MouseEventArgs e)
        {
            if (!_isMouseDownOnPill)
            {
                return;
            }

            Point current = GetCursorPositionDip();
            double dx = current.X - _dragStartScreenDip.X;
            double dy = current.Y - _dragStartScreenDip.Y;

            if (!_isDragging && (Math.Abs(dx) > DragThreshold || Math.Abs(dy) > DragThreshold))
            {
                _isDragging = true;
                _hoverExpandTimer.Stop();
                _hoverCollapseTimer.Stop();
            }

            if (_isDragging)
            {
                Left = _windowStartLeft + dx;
                Top = _windowStartTop + dy;
            }
        }

        private void PillBorder_MouseLeftButtonUp(object sender, MouseButtonEventArgs e)
        {
            if (!_isMouseDownOnPill)
            {
                return;
            }

            _isMouseDownOnPill = false;
            if (PillBorder.IsMouseCaptured)
            {
                PillBorder.ReleaseMouseCapture();
            }

            if (_isDragging)
            {
                _isDragging = false;
                SyncPillPositionFromVisual();
                ClampPillToScreen();
                if (_isExpanded)
                {
                    RepositionForCurrentExpansion();
                }
                else
                {
                    Left = _pillLeft;
                    Top = _pillTop;
                }
                SaveSettings();
            }
            else
            {
                // Click toggles expand/pin/collapse cleanly.
                if (!_isExpanded)
                {
                    Expand(pinned: true);
                }
                else if (!_isPinnedExpanded)
                {
                    _isPinnedExpanded = true;
                    UpdatePinVisual();
                }
                else
                {
                    Collapse();
                }
            }

            e.Handled = true;
        }

        private void Window_KeyDown(object sender, KeyEventArgs e)
        {
            if (e.Key == Key.Escape && _isExpanded)
            {
                Collapse();
            }
        }

        private async void RefreshButton_Click(object sender, RoutedEventArgs e)
        {
            await RefreshQuotaAsync();
        }

        private void PinButton_Click(object sender, RoutedEventArgs e)
        {
            _isPinnedExpanded = !_isPinnedExpanded;
            UpdatePinVisual();
        }

        private void CloseCardButton_Click(object sender, RoutedEventArgs e)
        {
            Collapse();
        }

        private void ShowContextMenu_MouseRightButtonUp(object sender, MouseButtonEventArgs e)
        {
            _hoverExpandTimer.Stop();
            var menu = BuildWpfContextMenu();
            menu.PlacementTarget = sender as UIElement ?? PillBorder;
            menu.IsOpen = true;
            e.Handled = true;
        }

        #endregion

        #region Context Menu & System Tray

        private void InitializeTrayIcon()
        {
            _currentTrayDrawingIcon = TrayIconFactory.CreateStatusIcon(QuotaHealthLevel.Unknown);
            _trayIcon = new Forms.NotifyIcon
            {
                Icon = _currentTrayDrawingIcon,
                Text = "Antigravity + ChatGPT",
                Visible = true,
                ContextMenuStrip = BuildTrayContextMenu()
            };

            _trayIcon.MouseClick += (_, args) =>
            {
                if (args.Button == Forms.MouseButtons.Left)
                {
                    Dispatcher.Invoke(() =>
                    {
                        if (!IsVisible)
                        {
                            Show();
                        }
                        Activate();
                        if (!_isExpanded)
                        {
                            Expand(pinned: true);
                        }
                    });
                }
            };
        }

        private void UpdateTrayIconVisual(ProviderDisplay agy, ProviderDisplay codex)
        {
            if (_trayIcon == null) return;

            var worstHealth = (QuotaHealthLevel)Math.Max((int)agy.Health, (int)codex.Health);
            if ((agy.IsStale || codex.IsStale) && worstHealth != QuotaHealthLevel.Critical)
                worstHealth = QuotaHealthLevel.Warning;

            var nextIcon = TrayIconFactory.CreateStatusIcon(worstHealth);
            var oldIcon = _currentTrayDrawingIcon;
            _currentTrayDrawingIcon = nextIcon;
            _trayIcon.Icon = nextIcon;
            oldIcon?.Dispose();

            static string Summary(string name, ProviderDisplay data) =>
                $"{name}{(data.IsStale ? "*" : "")}  5h {data.FiveHour.Remaining}  周 {data.Weekly.Remaining}";
            _trayIcon.Text = Summary("Antigravity", agy) + "\n" + Summary("ChatGPT", codex);
        }

        private ContextMenu BuildWpfContextMenu()
        {
            var menu = new ContextMenu();

            var refreshItem = new MenuItem { Header = "立即刷新" };
            refreshItem.Click += async (_, _) => await RefreshQuotaAsync();
            menu.Items.Add(refreshItem);

            var toggleExpandItem = new MenuItem { Header = _isExpanded ? "收起详情" : "展开详情" };
            toggleExpandItem.Click += (_, _) =>
            {
                if (_isExpanded) Collapse();
                else Expand(pinned: true);
            };
            menu.Items.Add(toggleExpandItem);

            var hideItem = new MenuItem { Header = "隐藏到托盘" };
            hideItem.Click += (_, _) => Hide();
            menu.Items.Add(hideItem);

            menu.Items.Add(new Separator());

            var topmostItem = new MenuItem
            {
                Header = "始终置顶",
                IsCheckable = true,
                IsChecked = _settings.AlwaysOnTop
            };
            topmostItem.Click += (_, _) => SetAlwaysOnTop(!_settings.AlwaysOnTop);
            menu.Items.Add(topmostItem);

            var intervalMenu = new MenuItem { Header = "刷新频率" };
            AddIntervalWpfOption(intervalMenu, "每 1 分钟", 60);
            AddIntervalWpfOption(intervalMenu, "每 2 分钟（推荐）", 120);
            AddIntervalWpfOption(intervalMenu, "每 5 分钟", 300);
            menu.Items.Add(intervalMenu);

            var opacityMenu = new MenuItem { Header = "透明度" };
            AddOpacityWpfOption(opacityMenu, "75%", 0.75);
            AddOpacityWpfOption(opacityMenu, "85%（推荐）", 0.85);
            AddOpacityWpfOption(opacityMenu, "95%", 0.95);
            menu.Items.Add(opacityMenu);

            var resetPosItem = new MenuItem { Header = "重置到右上角" };
            resetPosItem.Click += (_, _) => ResetPosition();
            menu.Items.Add(resetPosItem);

            var autoStartItem = new MenuItem
            {
                Header = "开机自动启动",
                IsCheckable = true,
                IsChecked = SettingsStore.IsAutoStartEnabled()
            };
            autoStartItem.Click += (_, _) => ToggleAutoStart();
            menu.Items.Add(autoStartItem);

            menu.Items.Add(new Separator());

            var exitItem = new MenuItem { Header = "退出" };
            exitItem.Click += (_, _) => ExitApplication();
            menu.Items.Add(exitItem);

            return menu;
        }

        private void AddIntervalWpfOption(MenuItem parent, string label, int seconds)
        {
            var item = new MenuItem
            {
                Header = label,
                IsCheckable = true,
                IsChecked = _settings.RefreshIntervalSeconds == seconds
            };
            item.Click += (_, _) => SetRefreshInterval(seconds);
            parent.Items.Add(item);
        }

        private void AddOpacityWpfOption(MenuItem parent, string label, double opacity)
        {
            var item = new MenuItem
            {
                Header = label,
                IsCheckable = true,
                IsChecked = Math.Abs(_settings.Opacity - opacity) < 0.03
            };
            item.Click += (_, _) => SetOpacityLevel(opacity);
            parent.Items.Add(item);
        }

        private Forms.ContextMenuStrip BuildTrayContextMenu()
        {
            var menu = new Forms.ContextMenuStrip();
            menu.Opening += (_, _) =>
            {
                menu.Items.Clear();

                menu.Items.Add("立即刷新", null, async (_, _) => await Dispatcher.InvokeAsync(RefreshQuotaAsync));

                menu.Items.Add(
                    IsVisible ? "隐藏悬浮窗" : "显示悬浮窗",
                    null,
                    (_, _) => Dispatcher.Invoke(() =>
                    {
                        if (IsVisible) Hide();
                        else { Show(); Activate(); }
                    }));

                menu.Items.Add(new Forms.ToolStripSeparator());

                var topItem = new Forms.ToolStripMenuItem("始终置顶")
                {
                    Checked = _settings.AlwaysOnTop
                };
                topItem.Click += (_, _) => Dispatcher.Invoke(() => SetAlwaysOnTop(!_settings.AlwaysOnTop));
                menu.Items.Add(topItem);

                var intervalMenu = new Forms.ToolStripMenuItem("刷新频率");
                foreach (var (label, secs) in new[] { ("每 1 分钟", 60), ("每 2 分钟", 120), ("每 5 分钟", 300) })
                {
                    var opt = new Forms.ToolStripMenuItem(label) { Checked = _settings.RefreshIntervalSeconds == secs };
                    int captured = secs;
                    opt.Click += (_, _) => Dispatcher.Invoke(() => SetRefreshInterval(captured));
                    intervalMenu.DropDownItems.Add(opt);
                }
                menu.Items.Add(intervalMenu);

                var opacityMenu = new Forms.ToolStripMenuItem("透明度");
                foreach (var (label, op) in new[] { ("75%", 0.75), ("85%", 0.85), ("95%", 0.95) })
                {
                    var opt = new Forms.ToolStripMenuItem(label) { Checked = Math.Abs(_settings.Opacity - op) < 0.03 };
                    double captured = op;
                    opt.Click += (_, _) => Dispatcher.Invoke(() => SetOpacityLevel(captured));
                    opacityMenu.DropDownItems.Add(opt);
                }
                menu.Items.Add(opacityMenu);

                menu.Items.Add("重置到右上角", null, (_, _) => Dispatcher.Invoke(ResetPosition));

                var autoStartItem = new Forms.ToolStripMenuItem("开机自动启动")
                {
                    Checked = SettingsStore.IsAutoStartEnabled()
                };
                autoStartItem.Click += (_, _) => Dispatcher.Invoke(ToggleAutoStart);
                menu.Items.Add(autoStartItem);

                menu.Items.Add(new Forms.ToolStripSeparator());
                menu.Items.Add("退出", null, (_, _) => Dispatcher.Invoke(ExitApplication));
            };

            return menu;
        }

        private void SetAlwaysOnTop(bool enabled)
        {
            _settings.AlwaysOnTop = enabled;
            Topmost = enabled;
            SaveSettings();
        }

        private void SetRefreshInterval(int seconds)
        {
            _settings.RefreshIntervalSeconds = seconds;
            _pollTimer.Interval = TimeSpan.FromSeconds(seconds);
            UpdateRefreshStatus();
            SaveSettings();
        }

        private void SetOpacityLevel(double opacity)
        {
            _settings.Opacity = opacity;
            Opacity = opacity;
            SaveSettings();
        }

        private void ToggleAutoStart()
        {
            bool target = !SettingsStore.IsAutoStartEnabled();
            SettingsStore.SetAutoStart(target);
        }

        private void ExitApplication()
        {
            Close();
            Application.Current.Shutdown();
        }

        #endregion

        #region Screen, DPI & System Helpers

        private void SystemEvents_PowerModeChanged(object? sender, PowerModeChangedEventArgs e)
        {
            if (e.Mode == PowerModes.Resume)
            {
                _ = Dispatcher.InvokeAsync(async () =>
                {
                    await Task.Delay(3000);
                    await RefreshQuotaAsync();
                });
            }
        }

        private void SyncPillPositionFromVisual()
        {
            try
            {
                Point pillScreenPx = PillBorder.PointToScreen(new Point(0, 0));
                Point pillScreenDip = DeviceToDip(pillScreenPx);
                _pillLeft = pillScreenDip.X - ShadowMargin;
                _pillTop = pillScreenDip.Y - ShadowMargin;
            }
            catch
            {
                _pillLeft = Left;
                _pillTop = Top;
            }
        }

        private void ClampPillToScreen()
        {
            var workArea = GetWorkAreaForPoint(_pillLeft + ShadowMargin, _pillTop + ShadowMargin);
            double pillWidth = PillBorder.Width;
            double pillHeight = PillBorder.Height;

            double minLeft = workArea.Left - ShadowMargin;
            double maxLeft = workArea.Right - pillWidth - ShadowMargin;
            double minTop = workArea.Top - ShadowMargin;
            double maxTop = workArea.Bottom - pillHeight - ShadowMargin;

            if (maxLeft >= minLeft) _pillLeft = Math.Clamp(_pillLeft, minLeft, maxLeft);
            if (maxTop >= minTop) _pillTop = Math.Clamp(_pillTop, minTop, maxTop);
        }

        private Rect GetWorkAreaForPoint(double dipX, double dipY)
        {
            try
            {
                Point px = DipToDevice(new Point(dipX, dipY));
                var screen = Forms.Screen.FromPoint(new Drawing.Point((int)Math.Round(px.X), (int)Math.Round(px.Y)));
                var wa = screen.WorkingArea;
                Point tl = DeviceToDip(new Point(wa.Left, wa.Top));
                Point br = DeviceToDip(new Point(wa.Right, wa.Bottom));
                return new Rect(tl, br);
            }
            catch
            {
                return SystemParameters.WorkArea;
            }
        }

        private Point GetCursorPositionDip()
        {
            GetCursorPos(out var pt);
            return DeviceToDip(new Point(pt.X, pt.Y));
        }

        private Point DeviceToDip(Point devicePoint)
        {
            var source = PresentationSource.FromVisual(this);
            if (source?.CompositionTarget != null)
            {
                return source.CompositionTarget.TransformFromDevice.Transform(devicePoint);
            }
            return devicePoint;
        }

        private Point DipToDevice(Point dipPoint)
        {
            var source = PresentationSource.FromVisual(this);
            if (source?.CompositionTarget != null)
            {
                return source.CompositionTarget.TransformToDevice.Transform(dipPoint);
            }
            return dipPoint;
        }

        private void SaveSettings()
        {
            _settings.PillLeft = Math.Round(_pillLeft, 1);
            _settings.PillTop = Math.Round(_pillTop, 1);
            SettingsStore.Save(_settings);
        }

        private static SolidColorBrush CreateFrozenBrush(byte a, byte r, byte g, byte b)
        {
            var brush = new SolidColorBrush(Color.FromArgb(a, r, g, b));
            brush.Freeze();
            return brush;
        }

        #endregion
    }
}
