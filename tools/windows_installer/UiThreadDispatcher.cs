namespace BodockInstaller;

/// <summary>
/// Marshals UI-thread-only callbacks (such as accessing <c>WebView2.CoreWebView2</c>)
/// so callers on thread-pool continuations never touch UI objects before dispatching.
/// </summary>
internal static class UiThreadDispatcher
{
    public static void Dispatch(
        bool isDisposed,
        bool invokeRequired,
        Action<Action> beginInvoke,
        Action action)
    {
        if (isDisposed)
            return;

        if (invokeRequired)
        {
            beginInvoke(action);
            return;
        }

        action();
    }
}
