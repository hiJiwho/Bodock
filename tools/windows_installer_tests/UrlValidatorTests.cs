using BodockInstaller;
using Xunit;

namespace BodockInstallerTests;

public sealed class UrlValidatorTests
{
    private const string RealGitHubReleaseAssetRedirectUrl =
        "https://release-assets.githubusercontent.com/github-production-release-asset/1491055976/5962579f-d7e9-41da-b1f7-d4ba735b2007" +
        "?sp=r&sv=2018-11-09&sr=b&spr=https&se=2026-12-22T10%3A19%3A37Z" +
        "&rscd=attachment%3B+filename%3DCodock.Studio-0.5.1-win.zip" +
        "&rsct=application%2Foctet-stream" +
        "&skoid=96c2d410-5711-43a1-aedd-ab1947aa7ab0" +
        "&sig=pkcDq1G0E2d14hkKzu%2FqtJTq36vr2xKMZAeEk3wGeH4o%3D" +
        "&response-content-disposition=attachment%3B%20filename%3DCodock.Studio-0.5.1-win.zip" +
        "&response-content-type=application%2Foctet-stream";

    [Fact]
    public void AllowsGitHubReleaseAssetsRedirectWithPercentEncodedQueryParams()
    {
        Assert.False(UrlValidator.IsAllowedDownloadUrl(RealGitHubReleaseAssetRedirectUrl));
        Assert.True(UrlValidator.IsAllowedDownloadUrl(RealGitHubReleaseAssetRedirectUrl, isRedirect: true));
    }

    [Theory]
    [InlineData("https://github.com/hiJiwho/Codock/releases/download/v0.5.1/Codock.Studio-0.5.1-win.zip")]
    [InlineData("https://github.com/hiJiwho/Bodock-releases/releases/latest/download/bodock-launcher-windows.zip")]
    public void AllowsTrustedDownloadUrls(string url)
    {
        Assert.True(UrlValidator.IsAllowedDownloadUrl(url));
    }

    [Theory]
    [InlineData("https://objects.githubusercontent.com/github-production-release-asset-2e65be/123/456?rsct=application%2Foctet-stream")]
    [InlineData("https://release-assets.githubusercontent.com/github-production-release-asset/123/456?sig=abc%2Fdef%3D")]
    public void AllowsRedirectOnlyGitHubAssetUrls(string url)
    {
        Assert.False(UrlValidator.IsAllowedDownloadUrl(url));
        Assert.True(UrlValidator.IsAllowedDownloadUrl(url, isRedirect: true));
    }

    [Theory]
    [InlineData("https://release-assets.githubusercontent.com/github-production-release-asset/%2e%2e/secret")]
    [InlineData("https://release-assets.githubusercontent.com/github-production-release-asset/a%2fb")]
    [InlineData("https://release-assets.githubusercontent.com/github-production-release-asset/a%5cb")]
    [InlineData("https://release-assets.githubusercontent.com/github-production-release-asset/../secret")]
    [InlineData("https://github.com/otheruser/Codock/releases/download/v1.0/app.zip")]
    [InlineData("http://release-assets.githubusercontent.com/github-production-release-asset/123/456")]
    [InlineData("https://evil.example.com/Codock.zip")]
    [InlineData("https://user:pass@release-assets.githubusercontent.com/asset.zip")]
    [InlineData("https://release-assets.githubusercontent.com:8443/asset.zip")]
    public void RejectsUnsafeOrUntrustedDownloadUrls(string url)
    {
        Assert.False(UrlValidator.IsAllowedDownloadUrl(url));
    }

    [Theory]
    [InlineData("https://github.com/hiJiwho/Codock/releases/download/v0.5.1/Codock.Studio-0.5.1-win.zip", true)]
    [InlineData("https://github.com/hiJiwho/Codock/releases/latest", true)]
    [InlineData("https://github.com/hiJiwho/Bodock-releases/releases/latest", true)]
    [InlineData("https://windows.codock.install.753210.xyz/", true)]
    [InlineData("https://evil.example.com/phish", false)]
    [InlineData("javascript:alert(1)", false)]
    public void ValidatesExternalFallbackUrls(string url, bool expected)
    {
        Assert.Equal(expected, UrlValidator.IsAllowedExternalUrl(url));
    }

    [Theory]
    [InlineData("https://go.microsoft.com/fwlink/p/?LinkId=2124703", true)]
    [InlineData("https://msedge.sf.dl.delivery.mp.microsoft.com/filestreamingservice/files/4bc20d94-f9f6-4fe1-bc75-0d3a6987e74e/MicrosoftEdgeWebview2Setup.exe", true)]
    [InlineData("https://evil-microsoft.com/MicrosoftEdgeWebview2Setup.exe", false)]
    [InlineData("http://go.microsoft.com/fwlink/p/?LinkId=2124703", false)]
    [InlineData("https://go.microsoft.com/%2e%2e/evil.exe", false)]
    public void ValidatesWebView2BootstrapperUrls(string url, bool expected)
    {
        Assert.Equal(expected, UrlValidator.IsAllowedWebView2BootstrapperUrl(url));
    }

    [Theory]
    [InlineData("https://aka.ms/vs/17/release/vc_redist.x64.exe", true)]
    [InlineData("https://download.visualstudio.microsoft.com/download/pr/ced55bd0-7b56-4221-832d-ba87f2f40e8c/CC0FF0EB1DC3F5188AE6300FAEF32BF5BEEBA4BDD6E8E445A9184072096B713B/VC_redist.x64.exe", true)]
    [InlineData("https://download.visualstudio.microsoft.com/download/pr/11111111-2222-3333-4444-555555555555/0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef/VC_redist.x64.exe", true)]
    [InlineData("http://aka.ms/vs/17/release/vc_redist.x64.exe", false)]
    [InlineData("https://aka.ms/vs/17/release/vc_redist.x86.exe", false)]
    [InlineData("https://aka.ms/other", false)]
    [InlineData("https://aka.ms:8443/vs/17/release/vc_redist.x64.exe", false)]
    [InlineData("https://aka.ms/vs/17/release/../release/vc_redist.x64.exe", false)]
    [InlineData("https://download.visualstudio.microsoft.com/download/pr/not-a-guid/CC0FF0EB1DC3F5188AE6300FAEF32BF5BEEBA4BDD6E8E445A9184072096B713B/VC_redist.x64.exe", false)]
    [InlineData("https://download.visualstudio.microsoft.com/download/pr/ced55bd0-7b56-4221-832d-ba87f2f40e8c/short/VC_redist.x64.exe", false)]
    [InlineData("https://download.visualstudio.microsoft.com/download/pr/ced55bd0-7b56-4221-832d-ba87f2f40e8c/CC0FF0EB1DC3F5188AE6300FAEF32BF5BEEBA4BDD6E8E445A9184072096B713B/other.exe", false)]
    [InlineData("https://go.microsoft.com/fwlink/p/?LinkId=2124703", false)]
    [InlineData("https://evil.example.com/vs/17/release/vc_redist.x64.exe", false)]
    public void ValidatesVcRedistUrls(string url, bool expected)
    {
        Assert.Equal(expected, UrlValidator.IsAllowedVcRedistUrl(url));
    }
}
