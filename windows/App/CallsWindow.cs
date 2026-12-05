using Microsoft.UI.Text;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Nearside.Engine;

namespace Nearside;

/// Calling from this PC: recent calls and contacts from the phone, and a keypad. The phone places
/// the call; with Wireless debugging its sound comes to this PC. Nothing is kept here: the lists are
/// fetched from the phone while the window is open (the same as the Mac's CallsWindow.swift).
public sealed class CallsWindow : Window
{
    private readonly SelectorBar lists = new();
    private readonly TextBox search = new() { PlaceholderText = "Search", Width = 200, Visibility = Visibility.Collapsed };
    private readonly ListView rows = new() { SelectionMode = ListViewSelectionMode.None };
    private readonly StackPanel notice = new() { Spacing = 6, MaxWidth = 320, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBox number = new() { PlaceholderText = "Number", FontSize = 22, TextAlignment = TextAlignment.Center, BorderThickness = new Thickness(0),
        Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), HorizontalAlignment = HorizontalAlignment.Stretch };
    private readonly TextBlock match = new() { FontSize = 12, Foreground = Blocks.Secondary, HorizontalAlignment = HorizontalAlignment.Center, Text = " " };
    private readonly Button call = new() { HorizontalAlignment = HorizontalAlignment.Center, Width = 170, Padding = new Thickness(0, 8, 0, 8) };
    private readonly TextBlock soundNote = new() { FontSize = 12, Foreground = Blocks.Secondary, TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Center };
    private readonly HyperlinkButton getMore = new() { Content = "Get More Features…", HorizontalAlignment = HorizontalAlignment.Center, FontSize = 12 };
    private readonly InfoBar problem = new() { Severity = InfoBarSeverity.Error, IsClosable = true, Title = "Can't call", Margin = new Thickness(12, 12, 12, 0) };
    private PhoneBookView? shownView;
    private string shownKey = "";
    private bool connected;

    public CallsWindow()
    {
        Title = "Calls";
        AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "Assets", "Nearside.ico"));
        SystemBackdrop = new MicaBackdrop();

        // Left: recent calls or contacts.
        lists.Items.Add(new SelectorBarItem { Text = "Recents", Tag = "recents", IsSelected = true });
        lists.Items.Add(new SelectorBarItem { Text = "Contacts", Tag = "contacts" });
        lists.SelectionChanged += (_, _) =>
        {
            search.Visibility = Showing == "contacts" ? Visibility.Visible : Visibility.Collapsed;
            Render(EngineHost.Current, force: true);
        };
        search.TextChanged += (_, _) => Render(EngineHost.Current, force: true);
        var bar = new Grid { ColumnSpacing = 8, Padding = new Thickness(12, 8, 12, 8) };
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        bar.Children.Add(lists);
        search.VerticalAlignment = VerticalAlignment.Center;
        search.HorizontalAlignment = HorizontalAlignment.Right;
        Grid.SetColumn(search, 1);
        bar.Children.Add(search);
        var left = new Grid { BorderThickness = new Thickness(0, 0, 1, 0), BorderBrush = (Brush)Application.Current.Resources["DividerStrokeColorDefaultBrush"] };
        left.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        left.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        left.Children.Add(bar);
        Grid.SetRow(rows, 1);
        left.Children.Add(rows);
        Grid.SetRow(notice, 1);
        left.Children.Add(notice);

        // Right: the keypad. Only digits and a leading +: codes with * and # change the phone's
        // settings, so they're never sent from here.
        number.TextChanged += (_, _) =>
        {
            var kept = new string(number.Text.Where(c => char.IsDigit(c) || " +-()".Contains(c)).Take(24).ToArray());
            if (kept != number.Text) { number.Text = kept; number.SelectionStart = kept.Length; return; }
            UpdateKeypad();
        };
        number.KeyDown += (_, e) => { if (e.Key == Windows.System.VirtualKey.Enter) { PlaceTyped(); e.Handled = true; } };
        var keys = new Grid { RowSpacing = 10, ColumnSpacing = 14, HorizontalAlignment = HorizontalAlignment.Center };
        for (var i = 0; i < 3; i++) keys.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        for (var i = 0; i < 4; i++) keys.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        (string Key, string Letters)[] pad = [("1", ""), ("2", "ABC"), ("3", "DEF"), ("4", "GHI"), ("5", "JKL"), ("6", "MNO"),
            ("7", "PQRS"), ("8", "TUV"), ("9", "WXYZ"), ("+", ""), ("0", ""), ("⌫", "")];
        for (var i = 0; i < pad.Length; i++)
        {
            var key = Key(pad[i].Key, pad[i].Letters);
            Grid.SetRow(key, i / 3);
            Grid.SetColumn(key, i % 3);
            keys.Children.Add(key);
        }
        call.Content = new StackPanel
        {
            Orientation = Orientation.Horizontal, Spacing = 8,
            Children = { new FontIcon { Glyph = "", FontSize = 14 }, new TextBlock { Text = "Call" } },
        };
        call.Style = (Style)Application.Current.Resources["AccentButtonStyle"];
        call.Click += (_, _) => PlaceTyped();
        getMore.Click += (_, _) => LockedPrompt.Show?.Invoke("Call sound on this PC");
        problem.Closed += (_, _) => EngineHost.Command("phoneBookDismissProblem");
        var keypad = new StackPanel
        {
            Spacing = 14, VerticalAlignment = VerticalAlignment.Center, Padding = new Thickness(18, 0, 18, 0),
            Children = { new StackPanel { Spacing = 2, Children = { number, match } }, keys, call, soundNote, getMore },
        };
        var right = new Grid { Background = (Brush)Application.Current.Resources["LayerFillColorDefaultBrush"] };
        right.Children.Add(keypad);
        problem.VerticalAlignment = VerticalAlignment.Top;
        right.Children.Add(problem);

        var split = new Grid();
        split.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        split.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(280) });
        split.Children.Add(left);
        Grid.SetColumn(right, 1);
        split.Children.Add(right);
        Content = split;

        Closed += (_, _) =>
        {
            EngineHost.Changed -= OnChanged;
            EngineHost.Command("phoneBookOpen", new { open = false });
        };
        EngineHost.Changed += OnChanged;
        EngineHost.Command("phoneBookOpen", new { open = true }); // fetches the lists
        Render(EngineHost.Current, force: true);
    }

    public void ShowCentered()
    {
        var scale = Win32.GetDpiForWindow(Microsoft.UI.Win32Interop.GetWindowFromWindowId(AppWindow.Id)) / 96.0;
        AppWindow.Resize(new Windows.Graphics.SizeInt32((int)(760 * scale), (int)(600 * scale)));
        var area = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Primary).WorkArea;
        AppWindow.Move(new Windows.Graphics.PointInt32(area.X + (area.Width - AppWindow.Size.Width) / 2,
                                                         area.Y + (area.Height - AppWindow.Size.Height) / 2));
        Activate();
        number.Focus(FocusState.Programmatic);
    }

    private string Showing => lists.SelectedItem?.Tag as string ?? "recents";

    private void OnChanged(Snapshot s) => Render(s, force: false);

    private void Render(Snapshot s, bool force)
    {
        var view = s.PhoneBook;
        connected = s.Connected;
        var simple = s.Locked.Contains("callAudio");
        soundNote.Text = simple
            ? "Calls you place here talk on your phone. Call sound on this PC needs Wireless debugging."
            : "Calls you place here talk through this PC. Move one to the phone from its card.";
        getMore.Visibility = simple ? Visibility.Visible : Visibility.Collapsed;
        problem.Message = view?.CallProblem ?? "";
        problem.IsOpen = view?.CallProblem != null;
        UpdateKeypad();

        // Why there's nothing to show, if so.
        string? title = null, why = null;
        var loading = false;
        if (!s.Connected) (title, why) = ($"{s.PhoneName} isn't connected", "Contacts and recent calls appear once the phone is back on the same Wi-Fi.");
        else if (view?.NeedsNewerPhoneApp == true) (title, why) = ("Update Nearside on your phone", $"The Nearside app on your {s.PhoneName} is from before the Calls window.");
        else if (Showing == "recents")
        {
            if (view?.RecentsProblem is { } p) (title, why) = ("Can't load recent calls", p);
            else if (view is not { RecentsLoaded: true }) loading = true;
            else if (view.Recents.Count == 0) (title, why) = ("No recent calls", "Calls on your phone show up here.");
        }
        else
        {
            if (view?.ContactsProblem is { } p) (title, why) = ("Can't load contacts", p);
            else if (view is not { ContactsLoaded: true }) loading = true;
            else if (Found(view).Count == 0)
                (title, why) = search.Text.Trim().Length == 0 ? ("No contacts", "Contacts with a phone number show up here.") : ("No matches", "No contact has that name or number.");
        }
        notice.Children.Clear();
        if (title != null)
        {
            notice.Children.Add(new TextBlock { Text = title, FontSize = 15, FontWeight = FontWeights.SemiBold, HorizontalAlignment = HorizontalAlignment.Center, TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Center });
            notice.Children.Add(new TextBlock { Text = why, FontSize = 12, Foreground = Blocks.Secondary, TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Center });
        }
        else if (loading)
        {
            notice.Children.Add(new ProgressRing { IsActive = true, HorizontalAlignment = HorizontalAlignment.Center });
        }
        notice.Visibility = notice.Children.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        rows.Visibility = notice.Visibility == Visibility.Visible ? Visibility.Collapsed : Visibility.Visible;
        if (view == null || rows.Visibility != Visibility.Visible) { shownView = null; return; }

        // Rebuilt only when the lists, the tab or the search changed (not for every other change).
        var key = Showing + "\n" + search.Text;
        if (!force && ReferenceEquals(view, shownView) && key == shownKey) return;
        shownView = view;
        shownKey = key;
        rows.Items.Clear();
        if (Showing == "recents") foreach (var r in view.Recents) rows.Items.Add(RecentRow(r));
        else foreach (var c in Found(view)) rows.Items.Add(ContactRow(c));
    }

    /// Contacts whose name or number has the search (the core's PhoneBook.search, here on the PC).
    private List<Contact> Found(PhoneBookView view)
    {
        var query = search.Text.Trim();
        if (query.Length == 0) return view.Contacts;
        var digits = new string(query.Where(char.IsDigit).ToArray());
        var numeric = digits.Length >= 2 && digits.Length == query.Count(c => !" +-()".Contains(c));
        return view.Contacts.Where(c => c.Name.Contains(query, StringComparison.CurrentCultureIgnoreCase)
            || numeric && c.Numbers.Any(n => new string(n.Number.Where(char.IsDigit).ToArray()).Contains(digits))).ToList();
    }

    private UIElement RecentRow(RecentCall r)
    {
        var missed = r.Kind is "missed" or "rejected";
        var red = new SolidColorBrush(Microsoft.UI.Colors.IndianRed);
        var kind = r.Kind switch
        {
            "outgoing" => "Outgoing", "incoming" => "Incoming", "missed" => "Missed", "rejected" => "Declined",
            "blocked" => "Blocked", _ => "Voicemail",
        };
        var parts = new List<string> { kind };
        if (r.Name != null && r.Number.Length > 0) parts.Insert(0, r.Number);
        if (r.Count > 1) parts.Add($"{r.Count} calls");
        else if (r.Duration > 0) parts.Add(Duration(r.Duration));
        var grid = new Grid { Padding = new Thickness(0, 6, 0, 6), ColumnSpacing = 10 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var icon = new FontIcon
        {
            Glyph = r.Kind switch { "outgoing" => "", "incoming" => "", "blocked" => "", _ => "" },
            FontSize = 13, Width = 18, VerticalAlignment = VerticalAlignment.Center,
            Foreground = missed ? red : Blocks.Secondary,
        };
        grid.Children.Add(icon);
        var words = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center };
        var title = new TextBlock { Text = r.Title, TextTrimming = TextTrimming.CharacterEllipsis };
        if (missed) title.Foreground = red;
        words.Children.Add(title);
        words.Children.Add(new TextBlock { Text = string.Join(", ", parts), FontSize = 12, Foreground = Blocks.Secondary, TextTrimming = TextTrimming.CharacterEllipsis });
        Grid.SetColumn(words, 1);
        grid.Children.Add(words);
        var when = new TextBlock { Text = When(r.When), FontSize = 12, Foreground = Blocks.Secondary, VerticalAlignment = VerticalAlignment.Center };
        Grid.SetColumn(when, 2);
        grid.Children.Add(when);
        var button = CallButton(r.Dialable, () => Place(r.Number));
        Grid.SetColumn(button, 3);
        grid.Children.Add(button);
        if (r.Dialable) grid.DoubleTapped += (_, _) => Place(r.Number);
        return grid;
    }

    private UIElement ContactRow(Contact c)
    {
        var grid = new Grid { Padding = new Thickness(0, 6, 0, 6), ColumnSpacing = 10 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var initials = string.Concat(c.Name.Split(' ', StringSplitOptions.RemoveEmptyEntries).Take(2).Select(w => char.ToUpper(w[0])));
        grid.Children.Add(new Border
        {
            Width = 32, Height = 32, CornerRadius = new CornerRadius(16), VerticalAlignment = VerticalAlignment.Center,
            Background = (Brush)Application.Current.Resources["SubtleFillColorSecondaryBrush"],
            Child = new TextBlock { Text = initials, FontSize = 12, FontWeight = FontWeights.SemiBold, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
        });
        var words = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center };
        words.Children.Add(new TextBlock { Text = c.Name, TextTrimming = TextTrimming.CharacterEllipsis });
        words.Children.Add(new TextBlock
        {
            Text = c.Numbers.Count == 1 ? Line(c.Numbers[0]) : $"{c.Numbers.Count} numbers",
            FontSize = 12, Foreground = Blocks.Secondary, TextTrimming = TextTrimming.CharacterEllipsis,
        });
        Grid.SetColumn(words, 1);
        grid.Children.Add(words);
        Button button;
        if (c.Numbers.Count == 1)
        {
            var only = c.Numbers[0].Number;
            button = CallButton(Dialable(only), () => Place(only));
        }
        else
        {
            button = CallButton(true, () => { });
            var menu = new MenuFlyout();
            foreach (var n in c.Numbers)
            {
                var item = new MenuFlyoutItem { Text = Line(n), IsEnabled = Dialable(n.Number) };
                item.Click += (_, _) => Place(n.Number);
                menu.Items.Add(item);
            }
            button.Flyout = menu;
            ToolTipService.SetToolTip(button, $"Call {c.Name}");
        }
        Grid.SetColumn(button, 2);
        grid.Children.Add(button);
        var first = c.Numbers.FirstOrDefault(n => Dialable(n.Number));
        if (first != null) grid.DoubleTapped += (_, _) => Place(first.Number);
        return grid;
    }

    private static string Line(ContactNumber n) => n.Label.Length == 0 ? n.Number : $"{n.Label}, {n.Number}";

    private static Button CallButton(bool enabled, Action action)
    {
        var button = new Button
        {
            Content = new FontIcon { Glyph = "", FontSize = 13 }, Width = 34, Height = 34, Padding = new Thickness(0),
            CornerRadius = new CornerRadius(17), IsEnabled = enabled, VerticalAlignment = VerticalAlignment.Center,
        };
        ToolTipService.SetToolTip(button, enabled ? "Call" : "Not a number Nearside can call");
        button.Click += (_, _) => action();
        return button;
    }

    private Button Key(string key, string letters)
    {
        var face = new StackPanel { Spacing = 0, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        if (key == "⌫") face.Children.Add(new FontIcon { Glyph = "", FontSize = 18 });
        else
        {
            face.Children.Add(new TextBlock { Text = key, FontSize = 22, HorizontalAlignment = HorizontalAlignment.Center });
            face.Children.Add(new TextBlock { Text = letters, FontSize = 9, FontWeight = FontWeights.SemiBold, Foreground = Blocks.Secondary, Height = 12, HorizontalAlignment = HorizontalAlignment.Center });
        }
        var button = new Button { Content = face, Width = 60, Height = 60, CornerRadius = new CornerRadius(30), Padding = new Thickness(0) };
        if (key == "⌫") button.Style = (Style)Application.Current.Resources["SubtleButtonStyle"];
        AutomationProperties(button, key == "⌫" ? "Delete" : key);
        button.Click += (_, _) =>
        {
            if (key == "⌫") { if (number.Text.Length > 0) number.Text = number.Text[..^1]; }
            else if (key != "+" || number.Text.Length == 0) number.Text += key;
            number.SelectionStart = number.Text.Length;
        };
        return button;
    }

    private static void AutomationProperties(UIElement element, string name) =>
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(element, name);

    private void UpdateKeypad()
    {
        call.IsEnabled = connected && Dialable(number.Text);
        var digits = new string(number.Text.Where(char.IsDigit).ToArray());
        string? name = null;
        if (digits.Length >= 6 && EngineHost.Current.PhoneBook is { } view)
        {
            name = view.Contacts.FirstOrDefault(c => c.Numbers.Any(n => SameNumber(n.Number, number.Text)))?.Name;
        }
        match.Text = name ?? " ";
    }

    private void PlaceTyped()
    {
        if (connected && Dialable(number.Text)) Place(number.Text);
    }

    private static void Place(string n)
    {
        Log.Info("calls: placing a call from the Calls window");
        EngineHost.Command("callPlace", new { number = n });
    }

    /// The core's PhoneCalls.dialable: digits with an optional leading +, 3 to 20 of them.
    private static bool Dialable(string text)
    {
        var kept = new string(text.Trim().Where(c => !" -(). ".Contains(c)).ToArray());
        return kept.Length is >= 3 and <= 20 && kept.Any(char.IsDigit)
            && kept.Select((c, i) => char.IsAsciiDigit(c) || c == '+' && i == 0).All(ok => ok);
    }

    /// The core's MessagesStore.sameNumber: the last 8 digits.
    private static bool SameNumber(string a, string b)
    {
        var da = new string(a.Where(char.IsDigit).ToArray());
        var db = new string(b.Where(char.IsDigit).ToArray());
        return da.Length > 0 && db.Length > 0 ? da[Math.Max(0, da.Length - 8)..] == db[Math.Max(0, db.Length - 8)..] : a == b;
    }

    private static string Duration(int s) => s < 60 ? $"{s} s" : s < 3600 ? $"{s / 60} min" : $"{s / 3600} h {s % 3600 / 60} min";

    private static string When(DateTimeOffset when)
    {
        var local = when.LocalDateTime;
        if (local.Date == DateTime.Today) return local.ToString("t");
        if (local.Date == DateTime.Today.AddDays(-1)) return "Yesterday";
        if (local > DateTime.Today.AddDays(-6)) return local.ToString("dddd");
        return local.ToString("d");
    }
}
