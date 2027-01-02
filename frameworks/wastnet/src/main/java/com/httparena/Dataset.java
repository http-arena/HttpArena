package com.httparena;

import io.github.wycst.wast.json.JSON;

import java.nio.file.Files;
import java.nio.file.Paths;
import java.util.ArrayList;
import java.util.List;

/** The 50-item dataset mounted at {@code /data/dataset.json}, read once at startup. */
final class Dataset {

    private static final List<JsonResult.Item> TEMPLATE = load();
    private static final ThreadLocal<List<JsonResult.Item>> SHARDS = ThreadLocal.withInitial(Dataset::copy);

    private Dataset() {
    }

    private static List<JsonResult.Item> load() {
        try {
            byte[] bytes = Files.readAllBytes(Paths.get("/data/dataset.json"));
            return JSON.parseArray(bytes, JsonResult.Item.class);
        } catch (Exception e) {
            throw new IllegalStateException("cannot read /data/dataset.json", e);
        }
    }

    private static List<JsonResult.Item> copy() {
        List<JsonResult.Item> copy = new ArrayList<JsonResult.Item>(TEMPLATE.size());
        for (JsonResult.Item src : TEMPLATE) {
            JsonResult.Item item = new JsonResult.Item();
            item.id = src.id;
            item.name = src.name;
            item.category = src.category;
            item.price = src.price;
            item.quantity = src.quantity;
            item.active = src.active;
            item.tags = src.tags;
            item.rating = src.rating;
            copy.add(item);
        }
        return copy;
    }

    static List<JsonResult.Item> items() {
        return SHARDS.get();
    }
}
