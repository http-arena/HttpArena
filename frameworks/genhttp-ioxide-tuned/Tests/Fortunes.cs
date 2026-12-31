using System.Text;

using GenHTTP.Api.Protocol;
using GenHTTP.Modules.Webservices;

using genhttp.Infrastructure;
using genhttp.Templates;

namespace genhttp.Tests;

public class Fortunes
{

    // GET /fortunes -> all rows and one added per request, sorted and rendered by a Razor template
    [ResourceMethod]
    public async Task<IResponse> Render(IRequest request)
    {
        var fortunes = new List<Fortune>(201);

        await Postgres.Pool.QueryAsync("SELECT id, message FROM fortune", default,
                                       row => fortunes.Add(new(Postgres.ParseInt(row.Field(0)), Encoding.UTF8.GetString(row.Field(1)))));

        fortunes.Add(new(0, "Additional fortune added at request time."));

        fortunes.Sort(static (a, b) => string.CompareOrdinal(a.Message, b.Message));

        return request.Respond()
                      .Content(new RazorContent(FortunesPage.Create(fortunes)))
                      .Build();
    }

}
