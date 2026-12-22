using BodockInstaller;
using Xunit;

namespace BodockInstallerTests;

public class UiThreadDispatcherTests
{
    [Fact]
    public void Dispatch_WhenInvokeRequired_MarshalsBeforeRunningAction()
    {
        var events = new List<string>();
        var coreAccessedDirectly = false;

        UiThreadDispatcher.Dispatch(
            isDisposed: false,
            invokeRequired: true,
            beginInvoke: cb =>
            {
                events.Add("beginInvoke");
                cb();
            },
            action: () =>
            {
                events.Add("action");
                if (events[0] != "beginInvoke")
                    coreAccessedDirectly = true;
            });

        Assert.False(coreAccessedDirectly);
        Assert.Equal(new[] { "beginInvoke", "action" }, events);
    }

    [Fact]
    public void Dispatch_WhenOnUiThread_ExecutesActionDirectlyWithoutBeginInvoke()
    {
        var beginInvokeCalled = false;
        var actionCalled = false;

        UiThreadDispatcher.Dispatch(
            isDisposed: false,
            invokeRequired: false,
            beginInvoke: _ => beginInvokeCalled = true,
            action: () => actionCalled = true);

        Assert.False(beginInvokeCalled);
        Assert.True(actionCalled);
    }

    [Fact]
    public void Dispatch_WhenDisposed_SkipsBothBeginInvokeAndAction()
    {
        var beginInvokeCalled = false;
        var actionCalled = false;

        UiThreadDispatcher.Dispatch(
            isDisposed: true,
            invokeRequired: true,
            beginInvoke: _ => beginInvokeCalled = true,
            action: () => actionCalled = true);

        Assert.False(beginInvokeCalled);
        Assert.False(actionCalled);
    }
}
