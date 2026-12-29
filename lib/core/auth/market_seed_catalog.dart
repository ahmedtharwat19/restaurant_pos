/// Market, juice, cigarette and coffee items seeded into new databases.
///
/// Pure Dart (no Flutter/IO imports) so web builds and localization helpers
/// can share the same canonical names, prices, costs and barcodes.
library;

class MarketSeedItem {
  const MarketSeedItem({
    required this.id,
    required this.categoryId,
    required this.nameEn,
    required this.nameAr,
    required this.price,
    required this.cost,
    required this.barcode,
  });

  final String id;
  final String categoryId;
  final String nameEn;
  final String nameAr;
  final int price;
  final int cost;
  final String barcode;
}

const List<MarketSeedItem> kMarketSeedCatalog = [
  MarketSeedItem(
      id: 'mk_hohos',
      categoryId: 'cat_market',
      nameEn: 'Hohos',
      nameAr: 'هوهوز',
      price: 1500,
      cost: 1000,
      barcode: '6221090000013'),
  MarketSeedItem(
      id: 'mk_twinkies',
      categoryId: 'cat_market',
      nameEn: 'Twinkies',
      nameAr: 'توينكيز',
      price: 1500,
      cost: 1000,
      barcode: '6221090000020'),
  MarketSeedItem(
      id: 'mk_oreo',
      categoryId: 'cat_market',
      nameEn: 'Oreo Original',
      nameAr: 'أوريو',
      price: 1500,
      cost: 1000,
      barcode: '6221090000037'),
  MarketSeedItem(
      id: 'mk_bisco',
      categoryId: 'cat_market',
      nameEn: 'Bisco Biscuits',
      nameAr: 'بسكويت بيسكو',
      price: 1000,
      cost: 650,
      barcode: '6221090000044'),
  MarketSeedItem(
      id: 'mk_chipsy',
      categoryId: 'cat_market',
      nameEn: 'Chipsy Salt',
      nameAr: 'شيبسي ملح',
      price: 1000,
      cost: 700,
      barcode: '6221090000051'),
  MarketSeedItem(
      id: 'mk_pringles',
      categoryId: 'cat_market',
      nameEn: 'Pringles Original',
      nameAr: 'برينجلز',
      price: 6500,
      cost: 4800,
      barcode: '6221090000068'),
  MarketSeedItem(
      id: 'mk_galaxy',
      categoryId: 'cat_market',
      nameEn: 'Galaxy Chocolate',
      nameAr: 'جالاكسي',
      price: 2500,
      cost: 1800,
      barcode: '6221090000075'),
  MarketSeedItem(
      id: 'mk_snickers',
      categoryId: 'cat_market',
      nameEn: 'Snickers',
      nameAr: 'سنيكرز',
      price: 2000,
      cost: 1400,
      barcode: '6221090000082'),
  MarketSeedItem(
      id: 'mk_kitkat',
      categoryId: 'cat_market',
      nameEn: 'KitKat',
      nameAr: 'كيت كات',
      price: 2000,
      cost: 1400,
      barcode: '6221090000099'),
  MarketSeedItem(
      id: 'mk_molto',
      categoryId: 'cat_market',
      nameEn: 'Molto Croissant',
      nameAr: 'مولتو كرواسون',
      price: 1500,
      cost: 1050,
      barcode: '6221090000105'),
  MarketSeedItem(
      id: 'mk_water',
      categoryId: 'cat_drinks',
      nameEn: 'Mineral Water',
      nameAr: 'مياه معدنية',
      price: 1000,
      cost: 600,
      barcode: '6221090000112'),
  MarketSeedItem(
      id: 'mk_redbull',
      categoryId: 'cat_drinks',
      nameEn: 'Red Bull Energy',
      nameAr: 'ريد بول',
      price: 6500,
      cost: 5000,
      barcode: '6221090000129'),
  MarketSeedItem(
      id: 'mk_orange_juice',
      categoryId: 'cat_juices',
      nameEn: 'Orange Juice',
      nameAr: 'عصير برتقال',
      price: 3500,
      cost: 1400,
      barcode: '6221090000136'),
  MarketSeedItem(
      id: 'mk_mango_juice',
      categoryId: 'cat_juices',
      nameEn: 'Mango Juice',
      nameAr: 'عصير مانجو',
      price: 3500,
      cost: 1400,
      barcode: '6221090000143'),
  MarketSeedItem(
      id: 'mk_lemon_mint',
      categoryId: 'cat_juices',
      nameEn: 'Lemon Mint Juice',
      nameAr: 'عصير ليمون بالنعناع',
      price: 3500,
      cost: 1200,
      barcode: '6221090000150'),
  MarketSeedItem(
      id: 'mk_beyti_juice',
      categoryId: 'cat_juices',
      nameEn: 'Beyti Orange Juice',
      nameAr: 'عصير بيتي برتقال',
      price: 1000,
      cost: 650,
      barcode: '6221090000167'),
  MarketSeedItem(
      id: 'mk_marlboro_red',
      categoryId: 'cat_cigarettes',
      nameEn: 'Marlboro Red',
      nameAr: 'مالبورو أحمر',
      price: 8000,
      cost: 7200,
      barcode: '6221090000174'),
  MarketSeedItem(
      id: 'mk_cleopatra_gold',
      categoryId: 'cat_cigarettes',
      nameEn: 'Cleopatra Gold',
      nameAr: 'كليوباترا جولد',
      price: 6500,
      cost: 5800,
      barcode: '6221090000181'),
  MarketSeedItem(
      id: 'mk_cleopatra_black',
      categoryId: 'cat_cigarettes',
      nameEn: 'Cleopatra Black',
      nameAr: 'كليوباترا بلاك',
      price: 7000,
      cost: 6200,
      barcode: '6221090000198'),
  MarketSeedItem(
      id: 'cf_turkish',
      categoryId: 'cat_coffee',
      nameEn: 'Turkish Coffee',
      nameAr: 'قهوة تركي',
      price: 3000,
      cost: 900,
      barcode: '6221090000204'),
  MarketSeedItem(
      id: 'cf_espresso',
      categoryId: 'cat_coffee',
      nameEn: 'Espresso',
      nameAr: 'إسبريسو',
      price: 3500,
      cost: 900,
      barcode: '6221090000211'),
  MarketSeedItem(
      id: 'cf_cappuccino',
      categoryId: 'cat_coffee',
      nameEn: 'Cappuccino',
      nameAr: 'كابتشينو',
      price: 4500,
      cost: 1300,
      barcode: '6221090000228'),
  MarketSeedItem(
      id: 'cf_latte',
      categoryId: 'cat_coffee',
      nameEn: 'Cafe Latte',
      nameAr: 'لاتيه',
      price: 4500,
      cost: 1300,
      barcode: '6221090000235'),
  MarketSeedItem(
      id: 'cf_nescafe_3in1',
      categoryId: 'cat_coffee',
      nameEn: 'Nescafe 3in1',
      nameAr: 'نسكافيه 3 في 1',
      price: 2000,
      cost: 1100,
      barcode: '6221090000242'),
];
