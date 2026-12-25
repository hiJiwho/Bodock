using System.Text.Json.Serialization;

namespace BodockInstaller;

internal sealed class WebInstallRequest
{
    [JsonPropertyName("action")]
    public string? Action { get; set; }

    [JsonPropertyName("url")]
    public string? Url { get; set; }

    [JsonPropertyName("apps")]
    public List<WebInstallAppItem>? Apps { get; set; }

    [JsonPropertyName("options")]
    public WebInstallOptions? Options { get; set; }
}

internal sealed class WebInstallAppItem
{
    [JsonPropertyName("id")]
    public string? Id { get; set; }

    [JsonPropertyName("downloadUrl")]
    public string? DownloadUrl { get; set; }

    [JsonPropertyName("sha256")]
    public string? Sha256 { get; set; }
}

internal sealed class WebInstallOptions
{
    [JsonPropertyName("createDesktopShortcut")]
    public bool CreateDesktopShortcut { get; set; } = true;

    [JsonPropertyName("createStartMenuShortcut")]
    public bool CreateStartMenuShortcut { get; set; } = true;

    [JsonPropertyName("launchAfterInstall")]
    public bool LaunchAfterInstall { get; set; } = true;
}

internal sealed class WebInstallResultItem
{
    [JsonPropertyName("id")]
    public string Id { get; set; } = string.Empty;

    [JsonPropertyName("status")]
    public string Status { get; set; } = "installed";

    [JsonPropertyName("installPath")]
    public string? InstallPath { get; set; }

    [JsonPropertyName("executablePath")]
    public string? ExecutablePath { get; set; }

    [JsonPropertyName("launched")]
    public bool Launched { get; set; }
}
