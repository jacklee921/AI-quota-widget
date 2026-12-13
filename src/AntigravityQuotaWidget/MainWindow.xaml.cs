using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Effects;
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
        private const double CardGap = 14.0;
        private const double CardWidth = 624.0;
        private const double DragThreshold = 4.0;

        private static readonly SolidColorBrush BrushGood = CreateFrozenBrush(52, 211, 153);
        private static readonly SolidColorBrush BrushWarning = CreateFrozenBrush(251, 191, 36);
        private static readonly SolidColorBrush BrushCritical = CreateFrozenBrush(248, 113, 113);
        private static readonly SolidColorBrush BrushMuted = CreateFrozenBrush(148, 163, 184);
        private static readonly SolidColorBrush BrushTextPrimary = CreateFrozenBrush(241, 245, 249);
        private static readonly SolidColorBrush BrushTextSubtle = CreateFrozenBrush(148, 163, 184);
        private static readonly SolidColorBrush BrushCardSurface = CreateFrozenBrush(18, 255, 255, 255);
        private static readonly SolidColorBrush BrushCardBorder = CreateFrozenBrush(24, 255, 255, 255);
        private static readonly SolidColorBrush BrushTrack = CreateFrozenBrush(34, 255, 255, 255);
        private static readonly SolidColorBrush BrushHitBridge = CreateFrozenBrush(1, 0, 0, 0);
        private static readonly SolidColorBrush BrushPinActiveBg = CreateFrozenBrush(48, 52, 211, 153);

        private readonly AgyUsageClient _usageClient = new();
        private readonly WidgetSettings _settings;
        private readonly DispatcherTimer _pollTimer;
        private readonly DispatcherTimer _countdownTimer;
        private readonly DispatcherTimer _hoverExpandTimer;
        private readonly DispatcherTimer _hoverCollapseTimer;
        private readonly CancellationTokenSource _lifetimeCts = new();

        private Forms.NotifyIcon? _trayIcon;
        private Drawing.Icon? _currentTrayDrawingIcon;
        private QuotaSnapshot? _lastSnapshot;
        private string? _lastError;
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
                if (_lastSnapshot != null)
                {
                    RenderSnapshot(_lastSnapshot);
                }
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
                double pillWinWidth = ActualWidth > 0 ? ActualWidth : 404;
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
            double pillWinWidth = ActualWidth > 0 ? ActualWidth : 404;
            _pillLeft = workArea.Right - pillWinWidth - 18;
            _pillTop = workArea.Top + 18;
            Left = _pillLeft;
            Top = _pillTop;
            SaveSettings();
        }

        private async Task RefreshQuotaAsync()
        {
            if (_isRefreshing)
            {
                return;
            }

            _isRefreshing = true;
            RefreshButton.IsEnabled = false;
            PillChevron.Text = "…";
            if (_lastSnapshot == null)
            {
                UpdatedAtText.Text = "正在查询额度...";
            }

            try
            {
                var result = await _usageClient.FetchAsync(_lifetimeCts.Token);
                if (result == null)
                {
                    return;
                }

                if (result.Success && result.Snapshot != null)
                {
                    _lastSnapshot = result.Snapshot;
                    _lastError = null;
                    RenderSnapshot(result.Snapshot);
                    HideError();
                }
                else
                {
                    _lastError = result.ErrorMessage ?? "获取额度失败";
                    ShowError(_lastError);
                    UpdateStatusDotForError();
                }
            }
            catch (OperationCanceledException)
            {
                // App shutting down.
            }
            catch (Exception ex)
            {
                _lastError = $"刷新异常：{ex.Message}";
                ShowError(_lastError);
                UpdateStatusDotForError();
            }
            finally
            {
                _isRefreshing = false;
                RefreshButton.IsEnabled = true;
                UpdateChevron();
            }
        }

        private void RenderSnapshot(QuotaSnapshot snapshot)
        {
            LoadingPlaceholder.Visibility = Visibility.Collapsed;

            // Collapsed pill shows Gemini 5h & Weekly remaining percentages.
            var g5h = snapshot.GeminiFiveHour;
            var gWeekly = snapshot.GeminiWeekly;

            if (g5h != null)
            {
                PillFiveHourText.Text = $"{g5h.RemainingPercent}%";
                PillFiveHourText.Foreground = GetHealthBrush(g5h.HealthLevel);
            }
            else
            {
                PillFiveHourText.Text = "--%";
                PillFiveHourText.Foreground = BrushMuted;
            }

            if (gWeekly != null)
            {
                PillWeeklyText.Text = $"{gWeekly.RemainingPercent}%";
                PillWeeklyText.Foreground = GetHealthBrush(gWeekly.HealthLevel);
            }
            else
            {
                PillWeeklyText.Text = "--%";
                PillWeeklyText.Foreground = BrushMuted;
            }

            var overallHealth = snapshot.OverallGeminiHealth;
            var statusBrush = GetHealthBrush(overallHealth);
            PillStatusDot.Fill = statusBrush;
            HeaderStatusDot.Fill = statusBrush;
            UpdateTrayIconVisual(overallHealth, g5h?.RemainingPercent, gWeekly?.RemainingPercent);

            var localUpdated = snapshot.FetchedAtUtc.ToLocalTime();
            UpdatedAtText.Text = $"更新于 {localUpdated:HH:mm:ss} · 每 {_settings.RefreshIntervalSeconds / 60} 分钟刷新";

            // Render all model groups in expanded card.
            GroupsPanel.Children.Clear();
            var nowUtc = DateTimeOffset.UtcNow;

            for (int i = 0; i < snapshot.Groups.Count; i++)
            {
                var group = snapshot.Groups[i];
                GroupsPanel.Children.Add(BuildGroupCard(group, nowUtc, isLast: i == snapshot.Groups.Count - 1));
            }

            if (_isExpanded)
            {
                RepositionForCurrentExpansion();
            }
        }

        private UIElement BuildGroupCard(QuotaGroup group, DateTimeOffset nowUtc, bool isLast)
        {
            var card = new Border
            {
                Background = BrushCardSurface,
                BorderBrush = BrushCardBorder,
                BorderThickness = new Thickness(1.5),
                CornerRadius = new CornerRadius(18),
                Padding = new Thickness(20, 16, 20, 18),
                Margin = new Thickness(0, 0, 0, isLast ? 0 : 14),
                ToolTip = string.IsNullOrWhiteSpace(group.Description) ? null : group.Description
            };

            var stack = new StackPanel();
            stack.Children.Add(new TextBlock
            {
                Text = FormatGroupDisplayName(group.Name),
                Foreground = BrushTextPrimary,
                FontSize = 22,
                FontWeight = FontWeights.SemiBold,
                Margin = new Thickness(0, 0, 0, 14)
            });

            for (int i = 0; i < group.Buckets.Count; i++)
            {
                stack.Children.Add(BuildBucketRow(group.Buckets[i], nowUtc, isLast: i == group.Buckets.Count - 1));
            }

            card.Child = stack;
            return card;
        }

        private UIElement BuildBucketRow(QuotaBucket bucket, DateTimeOffset nowUtc, bool isLast)
        {
            var accentBrush = GetHealthBrush(bucket.HealthLevel);
            string countdown = QuotaParser.FormatCountdown(bucket.ResetTimeUtc, nowUtc, bucket.RemainingFraction);
            string localReset = QuotaParser.FormatLocalResetTime(bucket.ResetTimeUtc);

            var container = new StackPanel
            {
                Margin = new Thickness(0, 0, 0, isLast ? 0 : 16),
                ToolTip = string.IsNullOrWhiteSpace(bucket.Description)
                    ? $"预计重置：{localReset}"
                    : $"预计重置：{localReset}\n{bucket.Description}"
            };

            var headerGrid = new Grid { Margin = new Thickness(0, 0, 0, 8) };
            headerGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            headerGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var labelText = new TextBlock
            {
                Text = bucket.DisplayLabel,
                Foreground = BrushTextSubtle,
                FontSize = 20,
                VerticalAlignment = VerticalAlignment.Center
            };
            Grid.SetColumn(labelText, 0);
            headerGrid.Children.Add(labelText);

            var rightPanel = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                VerticalAlignment = VerticalAlignment.Center
            };
            rightPanel.Children.Add(new TextBlock
            {
                Text = countdown,
                Foreground = BrushTextSubtle,
                FontSize = 18,
                VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(0, 0, 12, 0)
            });
            rightPanel.Children.Add(new TextBlock
            {
                Text = $"{bucket.RemainingPercent}%",
                Foreground = accentBrush,
                FontSize = 22,
                FontWeight = FontWeights.SemiBold,
                VerticalAlignment = VerticalAlignment.Center
            });
            Grid.SetColumn(rightPanel, 1);
            headerGrid.Children.Add(rightPanel);
            container.Children.Add(headerGrid);

            // Smooth rounded progress bar.
            const double barTotalWidth = 528.0;
            double fillWidth = Math.Round(barTotalWidth * Math.Clamp(bucket.RemainingFraction, 0.0, 1.0));
            if (bucket.RemainingFraction > 0 && fillWidth < 8)
            {
                fillWidth = 8;
            }

            var track = new Border
            {
                Height = 12,
                Width = barTotalWidth,
                HorizontalAlignment = HorizontalAlignment.Left,
                CornerRadius = new CornerRadius(6),
                Background = BrushTrack,
                ClipToBounds = true
            };

            var fill = new Border
            {
                Height = 12,
                Width = fillWidth,
                HorizontalAlignment = HorizontalAlignment.Left,
                CornerRadius = new CornerRadius(6),
                Background = accentBrush
            };

            track.Child = fill;
            container.Children.Add(track);
            return container;
        }

        private void ShowError(string message)
        {
            ErrorText.Text = message;
            ErrorBanner.Visibility = Visibility.Visible;
            if (_lastSnapshot == null)
            {
                LoadingPlaceholder.Visibility = Visibility.Collapsed;
                UpdatedAtText.Text = "获取额度失败";
            }
            if (_isExpanded)
            {
                RepositionForCurrentExpansion();
            }
        }

        private void HideError()
        {
            ErrorBanner.Visibility = Visibility.Collapsed;
        }

        private void UpdateStatusDotForError()
        {
            if (_lastSnapshot == null)
            {
                PillStatusDot.Fill = BrushMuted;
                HeaderStatusDot.Fill = BrushMuted;
                UpdateTrayIconVisual(QuotaHealthLevel.Unknown, null, null);
            }
            else
            {
                PillStatusDot.Fill = BrushWarning;
            }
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
            UpdateChevron();
            RepositionForCurrentExpansion();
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
            UpdateChevron();
        }

        private void RepositionForCurrentExpansion()
        {
            if (!_isExpanded)
            {
                return;
            }

            var workArea = GetWorkAreaForPoint(_pillLeft + ShadowMargin, _pillTop + ShadowMargin);

            // Temporarily ensure layout is measured so we know actual card height.
            DetailCardBorder.Measure(new Size(CardWidth, double.PositiveInfinity));
            double detailHeight = DetailCardBorder.DesiredSize.Height;
            double pillWidth = PillBorder.ActualWidth > 0 ? PillBorder.ActualWidth : 376.0;
            double pillHeight = PillBorder.ActualHeight > 0 ? PillBorder.ActualHeight : 68.0;

            double pillScreenTop = _pillTop + ShadowMargin;
            double pillScreenLeft = _pillLeft + ShadowMargin;

            bool expandUp = (pillScreenTop + pillHeight + CardGap + detailHeight) > workArea.Bottom
                            && (pillScreenTop - CardGap - detailHeight) >= workArea.Top;
            bool expandLeft = (pillScreenLeft + CardWidth) > workArea.Right;

            if (expandUp)
            {
                Grid.SetRow(DetailCardBorder, 0);
                Grid.SetRow(PillBorder, 1);
                DetailCardBorder.Margin = new Thickness(0, 0, 0, CardGap);
            }
            else
            {
                Grid.SetRow(PillBorder, 0);
                Grid.SetRow(DetailCardBorder, 1);
                DetailCardBorder.Margin = new Thickness(0, CardGap, 0, 0);
            }

            PillBorder.HorizontalAlignment = expandLeft ? HorizontalAlignment.Right : HorizontalAlignment.Left;
            DetailCardBorder.HorizontalAlignment = HorizontalAlignment.Left;

            UpdateLayout();

            double actualDetailHeight = DetailCardBorder.ActualHeight > 0 ? DetailCardBorder.ActualHeight : detailHeight;
            double actualDetailWidth = DetailCardBorder.ActualWidth > 0 ? DetailCardBorder.ActualWidth : CardWidth;
            double actualPillWidth = PillBorder.ActualWidth > 0 ? PillBorder.ActualWidth : pillWidth;

            double targetLeft = expandLeft
                ? _pillLeft - (actualDetailWidth - actualPillWidth)
                : _pillLeft;
            double targetTop = expandUp
                ? _pillTop - (actualDetailHeight + CardGap)
                : _pillTop;

            // Keep expanded card inside screen bounds.
            double minLeft = workArea.Left - ShadowMargin;
            double maxLeft = workArea.Right - actualDetailWidth - ShadowMargin;
            double minTop = workArea.Top - ShadowMargin;
            double maxTop = workArea.Bottom - (actualDetailHeight + CardGap + pillHeight) - ShadowMargin;

            if (maxLeft >= minLeft) targetLeft = Math.Clamp(targetLeft, minLeft, maxLeft);
            if (maxTop >= minTop) targetTop = Math.Clamp(targetTop, minTop, maxTop);

            Left = targetLeft;
            Top = targetTop;
        }

        private void UpdatePinVisual()
        {
            PinButton.Background = _isPinnedExpanded ? BrushPinActiveBg : Brushes.Transparent;
            PinButton.ToolTip = _isPinnedExpanded ? "取消固定（移出自动收起）" : "固定展开";
        }

        private void UpdateChevron()
        {
            if (_isRefreshing)
            {
                PillChevron.Text = "…";
                return;
            }
            PillChevron.Text = _isExpanded ? "▴" : "▾";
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
                Text = "Antigravity Quota",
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

        private void UpdateTrayIconVisual(QuotaHealthLevel health, int? fiveHourPct, int? weeklyPct)
        {
            if (_trayIcon == null)
            {
                return;
            }

            var nextIcon = TrayIconFactory.CreateStatusIcon(health);
            var oldIcon = _currentTrayDrawingIcon;
            _currentTrayDrawingIcon = nextIcon;
            _trayIcon.Icon = nextIcon;
            oldIcon?.Dispose();

            string tooltip = (fiveHourPct.HasValue && weeklyPct.HasValue)
                ? $"Antigravity | 5h {fiveHourPct}% · 周 {weeklyPct}%"
                : "Antigravity Quota";
            if (tooltip.Length > 63)
            {
                tooltip = tooltip.Substring(0, 63);
            }
            _trayIcon.Text = tooltip;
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
            if (_lastSnapshot != null)
            {
                RenderSnapshot(_lastSnapshot);
            }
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
            double pillWidth = PillBorder.ActualWidth > 0 ? PillBorder.ActualWidth : 376.0;
            double pillHeight = PillBorder.ActualHeight > 0 ? PillBorder.ActualHeight : 68.0;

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

        private static string FormatGroupDisplayName(string rawName)
        {
            if (rawName.Contains("Claude", StringComparison.OrdinalIgnoreCase))
            {
                return "Claude & GPT Models";
            }
            return rawName;
        }

        private static SolidColorBrush GetHealthBrush(QuotaHealthLevel level) => level switch
        {
            QuotaHealthLevel.Good => BrushGood,
            QuotaHealthLevel.Warning => BrushWarning,
            QuotaHealthLevel.Critical => BrushCritical,
            _ => BrushMuted
        };

        private static SolidColorBrush CreateFrozenBrush(byte r, byte g, byte b) =>
            CreateFrozenBrush(255, r, g, b);

        private static SolidColorBrush CreateFrozenBrush(byte a, byte r, byte g, byte b)
        {
            var brush = new SolidColorBrush(Color.FromArgb(a, r, g, b));
            brush.Freeze();
            return brush;
        }

        #endregion
    }
}
