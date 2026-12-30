use o3::data::bytes::text;

const MOST: i64 = 50;

#[pg::catalog(Item, Fortune, User)]
pub(crate) struct Catalog;

#[derive(pg::Columns, sark::Encode)]
pub(crate) struct Rating {
    score: i32,
    count: i32,
}

#[derive(pg::Table, sark::Encode)]
#[table("items")]
pub(crate) struct Item {
    id: i32,
    name: String,
    category: String,
    price: i32,
    quantity: i32,
    active: bool,
    tags: pg::Jsonb<String>,
    #[column(prefix = "rating_")]
    rating: Rating,
}

#[pg::queries]
impl Item {
    pub(crate) fn range(min: i32, max: i32, limit: i64) -> Rows<Item> {
        "SELECT id, name, category, price, quantity, active, tags, rating_score, rating_count
         FROM items WHERE price BETWEEN $1 AND $2 LIMIT $3"
    }

    pub(crate) fn find(id: i32) -> Option<Item> {
        "SELECT id, name, category, price, quantity, active, tags, rating_score, rating_count
         FROM items WHERE id = $1"
    }

    pub(crate) fn update(id: i32, name: &str, price: i32, quantity: i32) {
        "UPDATE items SET name = $2, price = $3, quantity = $4 WHERE id = $1"
    }
}

#[derive(sark::Decode)]
pub(crate) struct Change {
    pub(crate) name: String,
    pub(crate) price: i32,
    pub(crate) quantity: i32,
}

#[derive(pg::Table, sark::Encode)]
#[table("users")]
pub(crate) struct User {
    id: i32,
    name: String,
    email: String,
    plan: String,
}

#[pg::queries]
impl User {
    pub(crate) fn find(id: i32) -> Option<User> {
        "SELECT id, name, email, plan FROM users WHERE id = $1"
    }
}

#[derive(sark::Query)]
pub(crate) struct Filter {
    #[query(default = 10)]
    min: i32,
    #[query(default = 50)]
    max: i32,
    #[query(default = MOST)]
    limit: i64,
}

#[derive(sark::Encode)]
pub(crate) struct Found<'a> {
    items: pg::Rows<'a, Item>,
    count: usize,
}

impl Filter {
    pub(crate) fn query(&self) -> pg::Exec<'_, item::Range> {
        Item::range(self.min, self.max, self.limit.clamp(1, MOST))
    }
}

impl<'a> From<pg::Rows<'a, Item>> for Found<'a> {
    fn from(items: pg::Rows<'a, Item>) -> Self {
        Self {
            count: items.len(),
            items,
        }
    }
}

#[derive(pg::Table)]
#[table("fortune")]
pub(crate) struct Fortune {
    id: i32,
    message: String,
}

#[pg::queries]
impl Fortune {
    pub(crate) fn all() -> Rows<Fortune> {
        "SELECT id, message FROM fortune"
    }
}

const EXTRA: &str = "Additional fortune added at request time.";

#[derive(tent::Template)]
#[template(path = "src/fortunes.tent.html")]
pub(crate) struct Fortunes<'a> {
    rows: text::Sorted<'a, i32>,
}

impl<'a> Fortunes<'a> {
    pub(crate) fn sorted(found: pg::Rows<'a, Fortune>) -> Result<Self, pg::Error> {
        let mut rows = text::Sorted::with_capacity(found.len() + 1);
        rows.push(EXTRA, 0);
        for row in found {
            let row = row?;
            rows.push(row.message, row.id);
        }
        Ok(Self { rows })
    }
}
