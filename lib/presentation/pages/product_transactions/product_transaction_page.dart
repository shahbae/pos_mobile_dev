import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pos_mobile/theme/app_theme.dart';
import 'package:pos_mobile/data/models/product_model.dart';
import 'package:pos_mobile/data/models/product_variant_model.dart';
import 'package:pos_mobile/presentation/providers/duty_provider.dart';
import 'package:pos_mobile/presentation/widgets/kitchen_queue_strip.dart';
import 'package:pos_mobile/presentation/providers/checkout_pricing_provider.dart';
import 'package:pos_mobile/presentation/providers/pos_catalog_provider.dart';
import 'package:pos_mobile/presentation/providers/product_pagination_provider.dart';
import 'package:pos_mobile/presentation/providers/product_provider.dart';
import 'package:pos_mobile/presentation/providers/product_transaction_provider.dart';
import 'package:pos_mobile/presentation/providers/transaction_refresh.dart';
import 'package:pos_mobile/presentation/pages/product_transactions/checkout_page.dart';
import 'package:pos_mobile/presentation/widgets/offline_banner.dart';
import 'package:pos_mobile/presentation/widgets/topping_picker_sheet.dart';
import 'package:pos_mobile/presentation/widgets/variant_picker_sheet.dart';
import 'package:pos_mobile/utils/currency.dart';

class ProductTransactionPage extends ConsumerStatefulWidget {
  /// Memilih menu untuk jatah sendiri, dari halaman Jatah Saya. Yang bertugas
  /// penyaji juga sampai ke sini walau menu kasirnya tertutup.
  final bool ownAllowance;

  const ProductTransactionPage({super.key, this.ownAllowance = false});

  @override
  ConsumerState<ProductTransactionPage> createState() => _ProductTransactionPageState();
}

class _ProductTransactionPageState extends ConsumerState<ProductTransactionPage> {
  final _searchController = TextEditingController();
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Kembalikan layar ke kondisi awal setelah sebuah transaksi selesai: kotak
  /// pencarian kosong, tab kategori kembali ke "Semua", scroll ke atas, keyboard
  /// tertutup. Halaman ini tidak pernah dibuang dari stack selama alur checkout,
  /// jadi tanpa ini sisa transaksi pelanggan sebelumnya ikut terbawa.
  void _resetView() {
    final notifier = ref.read(productPaginationProvider.notifier);
    _searchController.clear();
    notifier.search('');
    notifier.selectCategory(null);
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    FocusScope.of(context).unfocus();
  }

  /// Alur tap produk: cek variant → (pilih variant) → (pilih topping) → masuk cart.
  Future<void> _onProductTap(BuildContext context, WidgetRef ref, Product product) async {
    final notifier = ref.read(productTransactionProvider.notifier);

    // Produk yang bahannya habis (product_ready == false) tak bisa dijual.
    // productReady == null (view lintas cabang) tetap diizinkan.
    if (!product.ready) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Produk ini stoknya habis'),
          backgroundColor: Colors.orange,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    // 1. Variant: pakai yang sudah embedded dari list produk; fallback fetch
    //    hanya bila ditandai punya variant tapi datanya belum ada.
    List<ProductVariant> variants = product.variants;
    if (product.hasVariants && variants.isEmpty) {
      try {
        variants = await ref.read(productVariantsProvider(product.id).future);
      } catch (_) {
        // Gagal mengambil daftar variant — biasanya jaringan. Dulu error ini
        // ditelan dan produknya tetap masuk keranjang tanpa variant: harganya
        // jatuh ke harga produk dan cup-nya tidak ikut terpotong. Sekarang
        // backend menolaknya saat bayar, jadi lebih baik gagal di sini
        // sekalian, sebelum kasir menyusun sisa pesanannya.
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Gagal memuat ukuran produk. Periksa koneksi, lalu coba lagi.'),
            backgroundColor: Colors.orange,
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
      if (!context.mounted) return;
      if (variants.isEmpty) {
        // Produk mengaku punya variant tapi daftarnya kosong — datanya tidak
        // konsisten, dan menjualnya tanpa variant akan ditolak backend.
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Ukuran produk ini belum diatur. Hubungi owner.'),
            backgroundColor: Colors.orange,
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
    }

    // 2. Bila produk punya variant aktif, kasir wajib memilih salah satu.
    ProductVariant? variant;
    if (variants.isNotEmpty) {
      variant = await showVariantPicker(context, product: product, variants: variants);
      if (variant == null) return; // dibatalkan
      if (!context.mounted) return;
    }

    // 3. Topping. Slot gratis diambil dari variant bila dipilih, kalau tidak
    //    dari produk. Buka picker bila salah satunya mengizinkan topping gratis.
    final hasFreeToppings =
        variant != null ? variant.hasFreeToppings : product.hasFreeToppings;
    if (hasFreeToppings) {
      final result = await showToppingPicker(context, product: product, variant: variant);
      if (result == null) return;
      notifier.addLineWithToppings(
        product,
        variant: variant,
        quantity: result.quantity,
        freeToppings: result.freeToppings,
        extraToppings: result.extraToppings,
      );
    } else {
      notifier.addToCart(product, variant: variant);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Transaksi baru saja selesai → bersihkan sisa layar transaksi sebelumnya.
    ref.listen(posResetSignalProvider, (_, __) => _resetView());

    final productState = ref.watch(productPaginationProvider);
    final cartState = ref.watch(productTransactionProvider);
    // Pita monitoring kasir menggantikan judul (revisi owner 21 Nov 2026), untuk
    // yang bertugas kasir di cabang aktif.
    final showQueue = !widget.ownAllowance && ref.watch(showKitchenStripProvider);

    return Scaffold(
      backgroundColor: AppTheme.bgLight,
      appBar: AppBar(
        title: showQueue ? const KitchenQueueStrip() : Text(widget.ownAllowance ? "Pesan Jatah" : "Pilih Produk"),
        centerTitle: !showQueue,
        titleSpacing: showQueue ? 0 : null,
      ),
      body: Column(
        children: [
          OfflineBanner(catalogFetchedAt: ref.watch(posCatalogProvider).catalog?.fetchedAt),
          Container(
            padding: const EdgeInsets.all(16.0),
            color: Colors.white,
            child: TextField(
              controller: _searchController,
              onChanged: (value) => ref.read(productPaginationProvider.notifier).search(value),
              decoration: InputDecoration(
                hintText: "Cari produk...",
                prefixIcon: const Icon(Icons.search, color: AppTheme.textSecondary),
                filled: true,
                fillColor: AppTheme.bgLight,
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: const BorderSide(color: AppTheme.brandBlue, width: 1.5),
                ),
              ),
            ),
          ),
          // Tab kategori (client-side). "Semua" + tiap kategori dari katalog.
          if (productState.categories.isNotEmpty)
            _CategoryTabs(
              categories: productState.categories,
              selectedId: productState.categoryId,
              onSelect: (id) =>
                  ref.read(productPaginationProvider.notifier).selectCategory(id),
            ),
          // Banner saat muat ulang katalog gagal — katalog lama tetap dipakai,
          // tapi kasir perlu tahu stoknya belum tentu terbaru.
          if (productState.error != null && productState.allItems.isNotEmpty)
            _StaleBanner(
              onRetry: () => ref.read(productPaginationProvider.notifier).loadAll(),
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => ref.read(productPaginationProvider.notifier).loadAll(),
              child: productState.loading && productState.allItems.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : productState.items.isEmpty
                    ? ListView(
                        // Harus scrollable walau kosong supaya tarik-refresh jalan.
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: [
                          const SizedBox(height: 80),
                          Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                productState.error != null
                                    ? "Gagal memuat produk. Tarik ke bawah untuk coba lagi."
                                    : "Produk tidak ditemukan",
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: AppTheme.textSecondary),
                              ),
                            ),
                          ),
                        ],
                      )
                    : GridView.builder(
                    controller: _scrollController,
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(16),
                    // Kartu sengaja dibuat lebih jangkung: sisa ruangnya jatuh
                    // ke gambar, karena kasir mengenali produk dari fotonya
                    // dulu, teks cuma konfirmasi.
                    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 220,
                      crossAxisSpacing: 16,
                      mainAxisSpacing: 16,
                      childAspectRatio: 0.68,
                    ),
                    itemCount: productState.items.length,
                    itemBuilder: (context, index) {
                      final product = productState.items[index];
                      // false = habis (dim + non-aktif). null = view lintas
                      // cabang (jangan tampilkan indikator). true = tersedia.
                      final soldOut = product.productReady == false;
                      return Opacity(
                        opacity: soldOut ? 0.5 : 1,
                        child: Container(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: AppTheme.borderLight),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.03),
                              blurRadius: 10,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: () => _onProductTap(context, ref, product),
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: SizedBox.expand(
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(16),
                                      child: _ProductThumb(imageUrl: product.imageUrl),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  product.name,
                                  style: const TextStyle(
                                    color: AppTheme.textPrimary,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  product.hasVariants
                                      ? "mulai ${formatRupiah(product.minVariantPriceNum)}"
                                      : formatRupiah(product.sellingPriceNum),
                                  style: const TextStyle(
                                    color: AppTheme.brandBlue,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 14,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  children: [
                                    // Indikator ketersediaan; disembunyikan bila
                                    // productReady == null (view lintas cabang).
                                    if (product.productReady != null)
                                      Text(
                                        soldOut ? "Habis" : "Tersedia",
                                        style: TextStyle(
                                          color: soldOut ? AppTheme.danger : Colors.green,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      )
                                    else
                                      const SizedBox.shrink(),
                                    const SizedBox(width: 6),
                                    // 🔥 = komisi kasir, ⭐ = poin KPI
                                    // up-selling. Besar di sebelah tombol +,
                                    // sesuai contoh owner 12 Des (K5);
                                    // mengecil sendiri di kartu yang sempit.
                                    Expanded(
                                      child: Align(
                                        alignment: Alignment.centerRight,
                                        child: product.upsellCommission > 0 || product.isUpsell
                                            ? FittedBox(
                                                fit: BoxFit.scaleDown,
                                                child: UpsellBadges(
                                                    fire: product.upsellCommission > 0, star: product.isUpsell),
                                              )
                                            : null,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.all(5),
                                      decoration: BoxDecoration(
                                        color: soldOut ? AppTheme.textSecondary : AppTheme.brandBlue,
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(Icons.add, color: Colors.white, size: 15),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      );
                    },
                  ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: cartState.items.isEmpty
          ? null
          : SafeArea(
              child: Container(
                margin: const EdgeInsets.all(16),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: [
                    BoxShadow(
                      color: AppTheme.brandBlue.withOpacity(0.2),
                      blurRadius: 20,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "${cartState.items.length} Item dipilih",
                          style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                        ),
                        Text(
                          // Sudah termasuk promo persen yang sedang berlaku.
                          // Jatah tanpa promo: harga menu + topping.
                          formatRupiah(widget.ownAllowance ? cartState.paidSubtotal : ref.watch(checkoutPricingProvider).total),
                          style: const TextStyle(
                            color: AppTheme.textPrimary,
                            fontWeight: FontWeight.w800,
                            fontSize: 18,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(width: 24),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => CheckoutPage(ownAllowance: widget.ownAllowance)),
                          );
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.brandBlue,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          elevation: 0,
                        ),
                        child: Text(
                          widget.ownAllowance ? "Lanjut" : "Checkout",
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

/// Peringatan bahwa katalog yang tampil berasal dari muat sebelumnya karena
/// refresh terakhir gagal — penanda "Tersedia/Habis" bisa sudah tidak akurat.
class _StaleBanner extends StatelessWidget {
  final VoidCallback onRetry;
  const _StaleBanner({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: Colors.orange.withOpacity(0.12),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Row(
        children: [
          const Icon(Icons.wifi_off_outlined, size: 16, color: Colors.orange),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              "Gagal memuat ulang. Stok yang tampil mungkin belum terbaru.",
              style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
            ),
          ),
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text("Coba lagi",
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}

/// Baris tab kategori yang bisa di-scroll horizontal. "Semua" (id null) selalu
/// paling depan, diikuti tiap kategori dari katalog.
class _CategoryTabs extends StatelessWidget {
  final List<ProductCategoryTab> categories;
  final int? selectedId;
  final ValueChanged<int?> onSelect;

  const _CategoryTabs({
    required this.categories,
    required this.selectedId,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.only(bottom: 12),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            _chip('Semua', selectedId == null, () => onSelect(null)),
            for (final c in categories) ...[
              const SizedBox(width: 8),
              _chip(c.name, selectedId == c.id, () => onSelect(c.id)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, bool selected, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        decoration: BoxDecoration(
          color: selected ? AppTheme.brandBlue : AppTheme.bgLight,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? AppTheme.brandBlue : AppTheme.borderLight,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : AppTheme.textSecondary,
            fontWeight: FontWeight.w700,
            fontSize: 13,
          ),
        ),
      ),
    );
  }
}

/// Gambar produk dengan fallback ikon (saat tidak ada URL / gagal dimuat).
///
/// Pakai [CachedNetworkImage] supaya gambar disimpan di disk: sekali diunduh,
/// pemakaian berikutnya (scroll balik, pindah kategori, bahkan buka ulang
/// aplikasi) langsung tampil tanpa loading dan tanpa hit jaringan.
class _ProductThumb extends StatelessWidget {
  final String? imageUrl;
  const _ProductThumb({required this.imageUrl});

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      color: AppTheme.bgLight,
      child: const Center(
        child: Icon(Icons.inventory_2_outlined, color: AppTheme.brandBlue, size: 48),
      ),
    );

    if (imageUrl == null) return placeholder;

    // Thumbnail grid kecil; decode seukuran tampilan saja agar hemat memori
    // dan tidak bikin frame drop saat scroll katalog panjang.
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cacheWidth = (220 * dpr).round();

    return CachedNetworkImage(
      imageUrl: imageUrl!,
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      memCacheWidth: cacheWidth,
      maxWidthDiskCache: cacheWidth,
      // Tanpa fade: gambar yang sudah tercache muncul instan, tidak berkedip.
      fadeInDuration: Duration.zero,
      fadeOutDuration: Duration.zero,
      placeholder: (_, __) => Container(color: AppTheme.bgLight),
      errorWidget: (_, __, ___) => placeholder,
    );
  }
}

/// Tanda produk up-selling di kotak produk (revisi owner 9 Des, T4): 🔥 =
/// menjualnya memberi komisi kasir, ⭐ = menambah poin KPI up-selling.
class UpsellBadges extends StatelessWidget {
  final bool fire;
  final bool star;
  const UpsellBadges({super.key, required this.fire, required this.star});

  @override
  Widget build(BuildContext context) {
    return Text(
      [if (fire) '🔥', if (star) '⭐'].join(),
      semanticsLabel: [if (fire) 'komisi up-sell', if (star) 'poin up-selling'].join(', '),
      // Tinggi dikunci supaya kartu bertanda sama tinggi dengan yang tidak.
      style: const TextStyle(fontSize: 22, height: 1.1),
      textScaler: TextScaler.noScaling,
    );
  }
}
