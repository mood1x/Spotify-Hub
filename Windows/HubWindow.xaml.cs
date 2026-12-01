using System;
using SystemIcons = System.Drawing.SystemIcons;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Input;
using Media = System.Windows.Media;
using Forms = System.Windows.Forms;

namespace SpotifyHub.Windows;

public partial class HubWindow : Window
{
    private static readonly (string Title, string Artist, Media.Color Color)[] DemoTracks =
    [
        ("After the Rain", "Lumen Field", Media.Color.FromRgb(88, 86, 214)),
        ("City Lights", "Static Coast", Media.Color.FromRgb(0, 128, 128))
    ];

    private readonly Forms.NotifyIcon tray;
    private readonly Forms.ToolStripMenuItem visibilityItem;
    private int track;
    private bool playing = true;
    private int lastAudibleVolume = 65;
    private Point anchor;

    public HubWindow()
    {
        InitializeComponent();
        var workArea = SystemParameters.WorkArea;
        anchor = new Point(workArea.Right - 24, workArea.Top + 24);
        SetExpanded(false);
        UpdateTrack();
        UpdatePlayback();
        UpdateMute();
        Volume.ValueChanged += (_, args) =>
        {
            if (args.NewValue > 0)
                lastAudibleVolume = (int)Math.Round(args.NewValue);
            UpdateMute();
        };

        var menu = new Forms.ContextMenuStrip();
        menu.Items.Add("Open Player", null, (_, _) => ShowPlayer());
        visibilityItem = new Forms.ToolStripMenuItem("Hide Hub", null, (_, _) => ToggleVisibility());
        menu.Items.Add(visibilityItem);
        menu.Items.Add(new Forms.ToolStripSeparator());
        menu.Items.Add("Quit Spotify Hub", null, (_, _) => Close());
        tray = new Forms.NotifyIcon { Icon = SystemIcons.Application, Text = Title, ContextMenuStrip = menu };
        tray.MouseClick += (_, args) =>
        {
            if (args.Button == Forms.MouseButtons.Left)
                ShowPlayer();
        };
        tray.Visible = true;
    }

    private void OpenPlayer(object sender, RoutedEventArgs args) => ShowPlayer();

    private void ShowPlayer()
    {
        SetExpanded(true);
        Show();
        visibilityItem.Text = "Hide Hub";
        Activate();
        PlayPause.Focus();
    }

    private void ToggleVisibility()
    {
        if (IsVisible)
        {
            SetExpanded(false);
            Hide();
        }
        else
        {
            Show();
        }
        visibilityItem.Text = IsVisible ? "Hide Hub" : "Show Hub";
    }

    private void SetExpanded(bool expanded)
    {
        var workArea = SystemParameters.WorkArea;
        Width = expanded ? 340 : 48;
        Height = expanded ? 200 : 48;
        Surface.CornerRadius = new CornerRadius(expanded ? 28 : 24);
        Waveform.Visibility = expanded ? Visibility.Collapsed : Visibility.Visible;
        Player.Visibility = expanded ? Visibility.Visible : Visibility.Collapsed;
        var growsLeft = anchor.X - workArea.Left >= Width || anchor.X - workArea.Left >= workArea.Right - anchor.X + 48;
        var growsDown = workArea.Bottom - anchor.Y >= Height || workArea.Bottom - anchor.Y >= anchor.Y - workArea.Top + 48;
        Left = Math.Clamp(growsLeft ? anchor.X - Width : anchor.X - 48, workArea.Left, Math.Max(workArea.Left, workArea.Right - Width));
        Top = Math.Clamp(growsDown ? anchor.Y : anchor.Y + 48 - Height, workArea.Top, Math.Max(workArea.Top, workArea.Bottom - Height));
    }

    private void DragPlayer(object sender, MouseButtonEventArgs args)
    {
        var start = new Point(Left, Top);
        DragMove();
        anchor.Offset(Left - start.X, Top - start.Y);
    }

    private void OnKeyDown(object sender, KeyEventArgs args)
    {
        if (args.Key != Key.Escape || Player.Visibility != Visibility.Visible)
            return;
        SetExpanded(false);
        Waveform.Focus();
        args.Handled = true;
    }

    private void PreviousTrack(object sender, RoutedEventArgs args) => MoveTrack(-1);
    private void NextTrack(object sender, RoutedEventArgs args) => MoveTrack(1);

    private void MoveTrack(int offset)
    {
        track = (track + offset + DemoTracks.Length) % DemoTracks.Length;
        UpdateTrack();
    }

    private void UpdateTrack()
    {
        var current = DemoTracks[track];
        TrackTitle.Text = current.Title;
        Artist.Text = current.Artist;
        Artwork.Background = new Media.SolidColorBrush(current.Color);
    }

    private void TogglePlayback(object sender, RoutedEventArgs args)
    {
        playing = !playing;
        UpdatePlayback();
    }

    private void UpdatePlayback()
    {
        PlayPause.Content = playing ? "⏸" : "▶";
        AutomationProperties.SetName(PlayPause, playing ? "Pause" : "Play");
    }

    private void ToggleMute(object sender, RoutedEventArgs args)
    {
        Volume.SetCurrentValue(System.Windows.Controls.Slider.ValueProperty,
            Volume.Value > 0 ? 0d : lastAudibleVolume);
    }

    private void UpdateMute()
    {
        var muted = Volume.Value == 0;
        Mute.Content = muted ? "🔇" : "🔊";
        AutomationProperties.SetName(Mute, muted ? "Unmute" : "Mute");
    }

    protected override void OnClosed(EventArgs args)
    {
        tray.Visible = false;
        var menu = tray.ContextMenuStrip;
        tray.Dispose();
        menu?.Dispose();
        base.OnClosed(args);
    }
}
