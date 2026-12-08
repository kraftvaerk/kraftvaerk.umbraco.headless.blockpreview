// Shared by every Kraftvaerk Umbraco package repo and compiled into each test project by Directory.Build.targets.
// Edit it in kraftvaerk-umbraco/shared/files and run sync-shared.ps1.
using System.Reflection;
using System.Reflection.Metadata;
using System.Reflection.Metadata.Ecma335;
using System.Reflection.PortableExecutable;
using Xunit;

namespace Kraftvaerk.Umbraco.Shared.Tests;

/// <summary>
/// Guards that hold for every package:
/// <list type="bullet">
/// <item>The test run really uses the Umbraco version it claims to test (build.ps1 test runs this project against the
/// floor, 17, 18 and 19 via -p:UmbracoCmsVersion).</item>
/// <item>Binary compatibility: the net10.0 asset is compiled against the floor version but also runs on later 17.x and
/// on 18, where members can move (e.g. IContentService.GetById(Guid) to IContentServiceBase&lt;T&gt;,
/// IPublishedContent.Id to IPublishedElement). Such a move only shows up at runtime as MissingMethodException, so every
/// type and member the package assembly references is resolved against the Umbraco version under test.</item>
/// </list>
/// </summary>
public class UmbracoCompatibilityTests
{
    private static string Metadata(string key) =>
        typeof(UmbracoCompatibilityTests).Assembly
            .GetCustomAttributes<AssemblyMetadataAttribute>()
            .Single(a => a.Key == key).Value
        ?? throw new InvalidOperationException($"Assembly metadata '{key}' is empty (see Directory.Build.targets).");

    private static Assembly UmbracoCore => typeof(global::Umbraco.Cms.Core.Constants).Assembly;

    [Fact]
    public void Runs_against_the_requested_Umbraco_version()
    {
        var expected = Metadata("UmbracoTestVersion");
        var actual = UmbracoCore.GetCustomAttribute<AssemblyInformationalVersionAttribute>()!.InformationalVersion.Split('+')[0];

        Assert.Equal(expected, actual);
    }

    [Fact]
    public void Runs_on_the_framework_that_matches_the_Umbraco_major()
    {
        var umbracoMajor = UmbracoCore.GetName().Version!.Major;

        // Umbraco 17 and 18 run on .NET 10, Umbraco 19 on .NET 11.
        Assert.Equal(umbracoMajor >= 19 ? 11 : 10, Environment.Version.Major);
    }

    [Fact]
    public void Every_type_and_member_the_package_references_exists_in_the_Umbraco_version_under_test()
    {
        var assembly = Assembly.Load(new AssemblyName(Metadata("KraftvaerkPackageAssembly")));
        var module = assembly.ManifestModule;

        using var stream = File.OpenRead(assembly.Location);
        using var pe = new PEReader(stream);
        var metadata = pe.GetMetadataReader();

        var failures = new List<string>();

        foreach (var handle in metadata.TypeReferences)
        {
            var typeRef = metadata.GetTypeReference(handle);
            var name = $"{metadata.GetString(typeRef.Namespace)}.{metadata.GetString(typeRef.Name)}";
            try
            {
                module.ResolveType(MetadataTokens.GetToken(handle));
            }
            catch (Exception ex) when (ex is TypeLoadException or FileNotFoundException or BadImageFormatException)
            {
                failures.Add($"type {name}: {ex.GetType().Name}: {ex.Message}");
            }
        }

        var resolved = 0;
        foreach (var handle in metadata.MemberReferences)
        {
            var memberRef = metadata.GetMemberReference(handle);
            var name = metadata.GetString(memberRef.Name);
            try
            {
                module.ResolveMember(MetadataTokens.GetToken(handle));
                resolved++;
            }
            catch (ArgumentException)
            {
                // Members of open generic types need the caller's generic context; their declaring type is still
                // covered by the type reference check above.
            }
            catch (Exception ex) when (ex is MissingMemberException or TypeLoadException or FileNotFoundException)
            {
                failures.Add($"member {name}: {ex.GetType().Name}: {ex.Message}");
            }
        }

        Assert.True(failures.Count == 0,
            $"Not resolvable against Umbraco {UmbracoCore.GetName().Version}:{Environment.NewLine}{string.Join(Environment.NewLine, failures)}");
        Assert.True(resolved > 0, "Expected to resolve the package's member references.");
    }
}
