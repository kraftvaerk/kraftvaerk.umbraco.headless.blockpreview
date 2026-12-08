using System.Reflection;
using Xunit;
using Xunit.Abstractions;

namespace Kraftvaerk.Umbraco.Headless.BlockPreview.Tests;

/// <summary>
/// Guards the test matrix itself: build.ps1 test runs this project against Umbraco 17, 18 and 19, and this
/// fails if a leg silently resolved a different Umbraco version than the one it claims to test.
/// </summary>
public class UmbracoVersionMatrixTests
{
    private readonly ITestOutputHelper _output;

    public UmbracoVersionMatrixTests(ITestOutputHelper output) => _output = output;

    [Fact]
    public void Runs_against_the_requested_Umbraco_version()
    {
        var expected = typeof(UmbracoVersionMatrixTests).Assembly
            .GetCustomAttributes<AssemblyMetadataAttribute>()
            .Single(a => a.Key == "ExpectedUmbracoCmsVersion").Value;

        var actual = typeof(global::Umbraco.Cms.Core.Constants).Assembly
            .GetCustomAttribute<AssemblyInformationalVersionAttribute>()!.InformationalVersion
            .Split('+')[0];

        _output.WriteLine($"Umbraco.Core {actual} on {System.Runtime.InteropServices.RuntimeInformation.FrameworkDescription}");
        Assert.Equal(expected, actual);
    }

    [Fact]
    public void Package_targets_the_framework_that_matches_the_Umbraco_major()
    {
        var umbracoMajor = typeof(global::Umbraco.Cms.Core.Constants).Assembly.GetName().Version!.Major;
        var runtimeMajor = Environment.Version.Major;

        // Umbraco 17/18 run on .NET 10, Umbraco 19 on .NET 11.
        Assert.Equal(umbracoMajor >= 19 ? 11 : 10, runtimeMajor);
    }
}
