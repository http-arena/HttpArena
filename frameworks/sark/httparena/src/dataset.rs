use sark::json;
use std::path;

#[derive(sark::Decode, sark::Encode)]
struct Rating {
    score: u64,
    count: u64,
}

#[derive(sark::Decode, sark::Encode)]
struct Item {
    id: u64,
    name: String,
    category: String,
    price: u64,
    quantity: u64,
    active: bool,
    tags: Vec<String>,
    rating: Rating,
}

#[derive(sark::Encode)]
struct Total<'a> {
    #[json(flatten)]
    item: &'a Item,
    total: u64,
}

#[derive(sark::Encode)]
pub(crate) struct Page<I> {
    items: I,
    count: usize,
}

pub(crate) struct Dataset(Vec<Item>);

impl Dataset {
    pub(crate) fn open(path: &path::Path) -> sark::Result<Self> {
        let text = std::fs::read(path)?;
        Ok(Self(json::Reader::parse(&text)?))
    }

    pub(crate) fn page(&self, count: usize, m: u32) -> Page<impl sark::Encode> {
        let items = self.0.iter().take(count);
        Page {
            count: items.len(),
            items: json::Each(items.map(move |item| Total {
                item,
                total: item.price * item.quantity * u64::from(m),
            })),
        }
    }
}
