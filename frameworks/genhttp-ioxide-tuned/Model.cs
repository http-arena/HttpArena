using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

namespace genhttp;

public sealed class DatasetItem
{
    public int Id { get; set; }
    public string Name { get; set; } = "";
    public string Category { get; set; } = "";
    public int Price { get; set; }
    public int Quantity { get; set; }
    public bool Active { get; set; }
    public List<string>? Tags { get; set; }
    public RatingInfo? Rating { get; set; }
}

public sealed class ProcessedItem
{
    public int Id { get; set; }
    public string Name { get; set; } = "";
    public string Category { get; set; } = "";
    public int Price { get; set; }
    public int Quantity { get; set; }
    public bool Active { get; set; }
    public List<string>? Tags { get; set; }
    public RatingInfo? Rating { get; set; }
    public long Total { get; set; }
}

public sealed record Fortune(int Id, string Message);

public sealed class RatingInfo
{
    public int Score { get; set; }
    public int Count { get; set; }
}

public sealed class ListWithCount<T>(List<T> items)
{

    public List<T> Items => items;

    public int Count => items.Count;

}

// Native AOT has no reflection based serialization, so System.Text.Json generates the metadata at
// build time. The options repeat GenHTTP's defaults (see Project.cs): if they differed, the
// serializer would ignore the generated write methods and go through the metadata instead.
[JsonSourceGenerationOptions(PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase, DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull)]
[JsonSerializable(typeof(List<DatasetItem>))]
[JsonSerializable(typeof(ListWithCount<DatasetItem>))]
[JsonSerializable(typeof(ListWithCount<ProcessedItem>))]
[JsonSerializable(typeof(JsonNode))]
[JsonSerializable(typeof(JsonObject))]
[JsonSerializable(typeof(JsonArray))]
[JsonSerializable(typeof(JsonValue))]
public sealed partial class ModelContext : JsonSerializerContext;
