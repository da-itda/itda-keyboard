using System.Windows.Automation;
using System.Windows.Automation.Text;

namespace KeyboardItda.Platform;

/// <summary>
/// The text around the caret in the focused field, read through UI Automation: what the
/// screen check compares a conversion's expected text against. Apps that do not expose
/// their text (most terminals) answer null, and the engine then decides without it.
/// </summary>
public static class FocusText
{
    public readonly record struct Around(string Before, string After);

    public static Around? Read(int limit = 200)
    {
        try
        {
            var element = AutomationElement.FocusedElement;
            if (element?.TryGetCurrentPattern(TextPattern.Pattern, out var found) != true) return null;
            var pattern = (TextPattern)found;
            var selection = pattern.GetSelection();
            if (selection.Length == 0) return null;
            var caret = selection[0];

            var before = pattern.DocumentRange.Clone();
            before.MoveEndpointByRange(TextPatternRangeEndpoint.End, caret, TextPatternRangeEndpoint.Start);
            before.MoveEndpointByRange(TextPatternRangeEndpoint.Start, caret, TextPatternRangeEndpoint.Start);
            before.MoveEndpointByUnit(TextPatternRangeEndpoint.Start, TextUnit.Character, -limit);

            var after = pattern.DocumentRange.Clone();
            after.MoveEndpointByRange(TextPatternRangeEndpoint.Start, caret, TextPatternRangeEndpoint.End);
            after.MoveEndpointByRange(TextPatternRangeEndpoint.End, caret, TextPatternRangeEndpoint.End);
            after.MoveEndpointByUnit(TextPatternRangeEndpoint.End, TextUnit.Character, limit);

            return new Around(before.GetText(-1), after.GetText(-1));
        }
        catch (Exception exception) when (exception is ElementNotAvailableException or InvalidOperationException
                                              or System.Runtime.InteropServices.COMException)
        {
            return null;
        }
    }

    /// <summary>How much is selected in the focused field: an address bar's suggested rest of the address.
    /// Null when the field does not say.</summary>
    public static int? SelectionLength()
    {
        try
        {
            var element = AutomationElement.FocusedElement;
            if (element?.TryGetCurrentPattern(TextPattern.Pattern, out var found) != true) return null;
            var selection = ((TextPattern)found).GetSelection();
            return selection.Length == 0 ? 0 : selection[0].GetText(-1).Length;
        }
        catch (Exception exception) when (exception is ElementNotAvailableException or InvalidOperationException
                                              or System.Runtime.InteropServices.COMException)
        {
            return null;
        }
    }

    /// <summary>All the focused field's text (for checks), or null.</summary>
    public static string? Document()
    {
        try
        {
            var element = AutomationElement.FocusedElement;
            if (element?.TryGetCurrentPattern(TextPattern.Pattern, out var text) == true)
                return ((TextPattern)text).DocumentRange.GetText(-1);
            if (element?.TryGetCurrentPattern(ValuePattern.Pattern, out var value) == true)
                return ((ValuePattern)value).Current.Value;
            return null;
        }
        catch (Exception exception) when (exception is ElementNotAvailableException or InvalidOperationException
                                              or System.Runtime.InteropServices.COMException)
        {
            return null;
        }
    }
}
