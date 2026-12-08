using Kraftvaerk.Umbraco.Headless.BlockPreview.Backend.Controllers;
using Kraftvaerk.Umbraco.Headless.BlockPreview.Backend.Exceptions;
using Kraftvaerk.Umbraco.Headless.BlockPreview.Backend.Models;
using Kraftvaerk.Umbraco.Headless.BlockPreview.Backend.Options;
using Kraftvaerk.Umbraco.Headless.BlockPreview.Backend.Services.BlockHelper;
using Kraftvaerk.Umbraco.Headless.BlockPreview.Backend.Services.BlockPreviewCache;
using Kraftvaerk.Umbraco.Headless.BlockPreview.Backend.Services.BlockPreviewSettings;
using Kraftvaerk.Umbraco.Headless.BlockPreview.Backend.Services.ContextCulture;
using Kraftvaerk.Umbraco.Headless.BlockPreview.Backend.Services.DomainResolver;
using Kraftvaerk.Umbraco.Headless.BlockPreview.Backend.Services.MvcRenderer;
using Kraftvaerk.Umbraco.Headless.BlockPreview.Backend.Services.PreviewDB;
using Kraftvaerk.Umbraco.Headless.BlockPreview.Backend.Services.RequestHelper;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using Newtonsoft.Json.Linq;
using Umbraco.Cms.Core.Models.DeliveryApi;
using Umbraco.Cms.Core.Models.PublishedContent;
using Xunit;

namespace Kraftvaerk.Umbraco.Headless.BlockPreview.Tests;

/// <summary>
/// The preview endpoint's orchestration: culture before element building (multilanguage, #4/#5/#6),
/// what is sent to the frontend, selector/template post-processing and error mapping.
/// </summary>
public class PreviewControllerTests
{
    private static readonly Guid PageKey = Guid.Parse("6e5c1f8b-08a6-4a0e-9d3f-6f1d6c0b2b11");
    private static readonly Guid ContentType = Guid.Parse("fb1c626d-b539-49be-9295-412f1bfe462a");

    private readonly Mock<IBlockHelper> _blockHelper = new();
    private readonly Mock<IRequestHelper> _requestHelper = new();
    private readonly Mock<IMvcBlockRenderer> _mvc = new(MockBehavior.Strict);
    private readonly Mock<IBlockPreviewCache> _cache = new();
    private readonly Mock<IPreviewDomainResolver> _domains = new();
    private readonly Mock<IContextCultureService> _culture = new();
    private readonly List<string> _calls = [];
    private HeadlessBlockPreviewOptions _options = new()
    {
        Host = "http://localhost:3217",
        Api = "/__blockpreview",
        Selector = "#__preview",
        Template = "<div class=\"__block-preview\">{{html}}</div>",
    };
    private BlockPreviewBackendModel? _posted;

    public PreviewControllerTests()
    {
        _culture.Setup(x => x.SetCulture(It.IsAny<string?>())).Callback((string? c) => _calls.Add($"culture:{c}"));
        _blockHelper.Setup(x => x.BuildElement(It.IsAny<string?>(), It.IsAny<string?>(), It.IsAny<Guid?>()))
            .Returns((string? json, string? type, Guid? _) =>
            {
                if (string.IsNullOrEmpty(json) || string.IsNullOrEmpty(type)) return null;
                _calls.Add($"build:{type}");
                return Element("testBlock");
            });
        _blockHelper.Setup(x => x.BuildApiElement(It.IsAny<BlockElement>()))
            .Returns((BlockElement e) => new ApiElement(e.Element.Key, e.Element.ContentType.Alias, new Dictionary<string, object?>()));
        _requestHelper.Setup(x => x.Post(It.IsAny<BlockPreviewBackendModel>(), It.IsAny<HeadlessBlockPreviewOptions>(), It.IsAny<CancellationToken>()))
            .Callback((BlockPreviewBackendModel m, HeadlessBlockPreviewOptions _, CancellationToken _) => _posted = m)
            .ReturnsAsync("<html><body><div id=\"__preview\"><h2>Hello</h2></div></body></html>");
        _requestHelper.Setup(x => x.TrimByCssSelector(It.IsAny<string>(), "#__preview")).Returns("<h2>Hello</h2>");
        _domains.Setup(x => x.Resolve(It.IsAny<Guid?>(), It.IsAny<string?>())).Returns("example.dk");
    }

    private Preview Controller()
    {
        var settings = new Mock<IBlockPreviewSettings>();
        settings.Setup(x => x.Options(It.IsAny<Guid?>(), It.IsAny<string?>(), It.IsAny<string?>())).Returns(() => _options);
        settings.Setup(x => x.FinalHtmlManipulation(It.IsAny<string>(), It.IsAny<Guid?>(), It.IsAny<string?>(), It.IsAny<string?>()))
            .Returns((string html, Guid? _, string? _, string? _) => html);

        return new Preview(_blockHelper.Object, _requestHelper.Object, _mvc.Object, Mock.Of<IPreviewDB>(), settings.Object,
            _cache.Object, _domains.Object, _culture.Object, NullLogger<Preview>.Instance)
        {
            ControllerContext = new ControllerContext { HttpContext = new DefaultHttpContext() },
        };
    }

    private static BlockPreviewFrontendModel Request(string? culture = "da-DK") => new()
    {
        Id = PageKey.ToString(),
        ContentType = ContentType.ToString(),
        Content = "{\"text\":\"Hello\"}",
        Settings = "{}",
        Culture = culture,
        Editor = "list",
    };

    private static BlockElement Element(string alias)
    {
        var contentType = new Mock<IPublishedContentType>();
        contentType.SetupGet(x => x.Alias).Returns(alias);
        var element = new Mock<IPublishedElement>();
        element.SetupGet(x => x.ContentType).Returns(contentType.Object);
        element.SetupGet(x => x.Key).Returns(Guid.NewGuid());
        return new BlockElement { Element = element.Object, RawData = new() { ["text"] = "Hello" }, RawJson = new JObject() };
    }

    [Fact]
    public async Task Culture_is_applied_before_any_element_is_built()
    {
        await Controller().GetPreview(Request("da-DK"));

        Assert.Equal("culture:da-DK", _calls.First());
        Assert.Contains(_calls, c => c.StartsWith("build:"));
    }

    [Fact]
    public async Task Frontend_receives_page_key_culture_and_raw_content()
    {
        await Controller().GetPreview(Request("da-DK"));

        Assert.NotNull(_posted);
        Assert.Equal(PageKey, _posted!.Key);
        Assert.Equal("da-DK", _posted.Culture);
        Assert.Equal("testBlock", _posted.Content.ContentType);
        Assert.Equal("Hello", _posted.RawContent["text"]);
        Assert.Null(_posted.Settings); // "{}" with no settings type builds no settings element
    }

    [Fact]
    public async Task Selector_and_template_shape_the_returned_html()
    {
        var result = Assert.IsType<OkObjectResult>(await Controller().GetPreview(Request()));

        var response = Assert.IsType<BlockPreviewResponse>(result.Value);
        Assert.Equal("<div class=\"__block-preview\"><h2>Hello</h2></div>", response.Html);
    }

    [Fact]
    public async Task Options_are_resolved_with_the_page_culture_and_domain()
    {
        var settings = new Mock<IBlockPreviewSettings>();
        settings.Setup(x => x.Options(It.IsAny<Guid?>(), It.IsAny<string?>(), It.IsAny<string?>())).Returns(_options);
        settings.Setup(x => x.FinalHtmlManipulation(It.IsAny<string>(), It.IsAny<Guid?>(), It.IsAny<string?>(), It.IsAny<string?>()))
            .Returns((string html, Guid? _, string? _, string? _) => html);
        var controller = new Preview(_blockHelper.Object, _requestHelper.Object, _mvc.Object, Mock.Of<IPreviewDB>(), settings.Object,
            _cache.Object, _domains.Object, _culture.Object, NullLogger<Preview>.Instance)
        {
            ControllerContext = new ControllerContext { HttpContext = new DefaultHttpContext() },
        };

        await controller.GetPreview(Request("en-US"));

        settings.Verify(x => x.Options(PageKey, "en-US", "example.dk"), Times.Once);
        settings.Verify(x => x.FinalHtmlManipulation(It.IsAny<string>(), PageKey, "en-US", "example.dk"), Times.Once);
    }

    [Fact]
    public async Task Cached_html_short_circuits_the_frontend()
    {
        _options = new HeadlessBlockPreviewOptions { EnableOutputCaching = true, Host = "http://x", Api = "/y" };
        string? cached = "<p>cached</p>";
        _cache.Setup(x => x.TryGet(It.IsAny<BlockPreviewFrontendModel>(), out cached)).Returns(true);

        var result = Assert.IsType<OkObjectResult>(await Controller().GetPreview(Request()));

        Assert.Equal("<p>cached</p>", Assert.IsType<BlockPreviewResponse>(result.Value).Html);
        _requestHelper.Verify(x => x.Post(It.IsAny<BlockPreviewBackendModel>(), It.IsAny<HeadlessBlockPreviewOptions>(), It.IsAny<CancellationToken>()), Times.Never);
    }

    [Theory]
    [InlineData(null, "type")]
    [InlineData("{}", null)]
    [InlineData(" ", "type")]
    public async Task Request_without_content_or_type_is_a_400_problem(string? content, string? type)
    {
        var request = Request();
        request.Content = content;
        request.ContentType = type;

        var result = Assert.IsType<ObjectResult>(await Controller().GetPreview(request));

        Assert.Equal(400, result.StatusCode);
        var problem = Assert.IsType<ProblemDetails>(result.Value);
        Assert.True(problem.Extensions.ContainsKey("correlationId"));
    }

    [Fact]
    public async Task Frontend_failure_surfaces_its_status_and_message()
    {
        _requestHelper.Setup(x => x.Post(It.IsAny<BlockPreviewBackendModel>(), It.IsAny<HeadlessBlockPreviewOptions>(), It.IsAny<CancellationToken>()))
            .ThrowsAsync(new BlockPreviewException("Frontend at http://localhost:3217 did not respond within 30 seconds.", 504));

        var result = Assert.IsType<ObjectResult>(await Controller().GetPreview(Request()));

        Assert.Equal(504, result.StatusCode);
        Assert.Contains("did not respond", Assert.IsType<ProblemDetails>(result.Value).Detail);
    }
}
