# Repo-specific input for the shared build.ps1 (identical in every Kraftvaerk Umbraco package repo).
# Package identity and version: repo.props. Umbraco versions: Directory.Build.props.
@{
    TestProject       = 'tests/Kraftvaerk.Umbraco.Headless.BlockPreview.Tests/Kraftvaerk.Umbraco.Headless.BlockPreview.Tests.csproj'

    # Backoffice extension (Vite): build.ps1 build runs npm ci + npm run <BuildScript> here. $null = none.
    Extension         = @{ Dir = 'src/Kraftvaerk.Umbraco.Headless.BlockPreview.Extension'; BuildScript = 'build' }

    # Example frontend started next to each site (run/e2e): node <NodeArguments> in Dir, with Env
    # ({Http}, {Https}, {Frontend} = this version's ports); ready when <ReadyPath> answers 200.
    Frontend          = @{
        Dir           = 'example-frontend'
        NodeArguments = @('server.js')
        Env           = @{ PORT = '{Frontend}' }
        ReadyPath     = '/'
    }

    # Dev sites and their fixed ports: 44<r><v> https, 54<r><v> http, 3<r><v> frontend; r = 2 for blockpreview.
    Sites             = @{
        '17' = @{ Project = 'sites/v17/BlockPreview.Site.V17.csproj'; Https = 44217; Http = 54217; Frontend = 3217 }
        '18' = @{ Project = 'sites/v18/BlockPreview.Site.V18.csproj'; Https = 44218; Http = 54218; Frontend = 3218 }
        '19' = @{ Project = 'sites/v19/BlockPreview.Site.V19.csproj'; Https = 44219; Http = 54219; Frontend = 3219 }
    }

    # A started site is ready when GET http://localhost:<http port><Path> answers 200 (and matches Match, if set).
    SiteReady         = @{ Path = '/umbraco/management/api/v1/server/status'; Match = '"Run"' }

    # nupkg validation (besides lib/net10.0 + lib/net11.0, README, icon and the dependency ranges).
    UmbracoDependency = 'Umbraco.Cms'
    NupkgFiles        = @(
        'appsettings-schema.headlessBlockPreview.json'
        'buildTransitive/Kraftvaerk.Umbraco.Headless.BlockPreview.targets'
        'buildTransitive/Kraftvaerk.Umbraco.Headless.BlockPreview.props'
        'staticwebassets/App_Plugins/Kraftvaerk.Umbraco.Headless.BlockPreview/umbraco-package.json'
        'staticwebassets/App_Plugins/Kraftvaerk.Umbraco.Headless.BlockPreview/dist.js'
    )
    NupkgForbidden    = @()
    # Its "version" must equal the package version.
    UmbracoPackageManifest = 'staticwebassets/App_Plugins/Kraftvaerk.Umbraco.Headless.BlockPreview/umbraco-package.json'
}
