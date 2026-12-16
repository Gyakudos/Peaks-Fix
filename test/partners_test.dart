import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vola_fix/data/database.dart';
import 'package:vola_fix/data/partner_tracking.dart';
import 'package:vola_fix/data/partners.dart';
import 'package:vola_fix/shell/app_access.dart';

void main() {
  test('partners save, reload sorted, and clamp the discount', () async {
    final db = AppDatabase.withExecutor(NativeDatabase.memory());
    addTearDown(db.close);
    expect(await loadPartners(db), isEmpty);
    await savePartners(db, const [
      Partner(
        id: '2',
        name: 'Zed Cellular',
        partsDiscountPercent: 15,
        labourDiscountPercent: 5,
      ),
      Partner(id: '1', name: 'Alpha Pawn', phone: '555'),
    ]);
    final loaded = await loadPartners(db);
    expect([for (final p in loaded) p.name], ['Alpha Pawn', 'Zed Cellular']);
    expect(loaded.last.partsDiscountPercent, 15);
    expect(loaded.last.labourDiscountPercent, 5);
    final legacy = Partner.fromJson({'id': 'x', 'discountPercent': 400});
    expect(legacy.partsDiscountPercent, 100);
    expect(legacy.labourDiscountPercent, 100);
  });

  test('partner discount splits across parts and labour', () {
    expect(
      invoiceDiscountCentsFor(
        subtotalCents: 30000,
        partsCents: 20000,
        labourCents: 10000,
        kind: InvoiceDiscountKind.none,
        value: 0,
        partnerPartsPercent: 10,
        partnerLabourPercent: 50,
      ),
      7000,
    );
    expect(
      invoiceDiscountCentsFor(
        subtotalCents: 30000,
        partsCents: 20000,
        labourCents: 0,
        kind: InvoiceDiscountKind.none,
        value: 0,
        partnerPartsPercent: 10,
      ),
      2000,
    );
  });

  test('tags keep a recommended price and full-kit contents', () async {
    final db = AppDatabase.withExecutor(NativeDatabase.memory());
    addTearDown(db.close);

    await savePartnerTags(db, const [
      PartnerTag(
        code: 'NTR1',
        label: 'Nintendo DS Lite',
        recommendedPriceCents: 10000,
        kitItems: ['NDS', 'Charger'],
      ),
    ]);
    final tags = await loadPartnerTags(db);
    expect(tags.single.code, 'NTR1');
    expect(tags.single.recommendedPriceCents, 10000);
    expect(tags.single.kitItems, ['NDS', 'Charger']);
    expect(partnerTagForTracking(tags, 'PFNTR1-000003')?.code, 'NTR1');
    expect(partnerTagForTracking(tags, 'PFOGX-000001'), isNull);
    expect(isFullKit(tags.single, ['nds', 'Charger']), isTrue);
    expect(isFullKit(tags.single, ['NDS']), isFalse);
  });

  test('partner retail sales remember price, buyer and sale ticket', () async {
    final db = AppDatabase.withExecutor(NativeDatabase.memory());
    addTearDown(db.close);

    await savePartnerResale(
      db,
      4,
      const PartnerResale(
        priceCents: 12500,
        note: 'charger',
        kitItems: ['NDS', 'Charger'],
      ),
    );
    final resales = await loadPartnerResales(db);
    expect(resales[4]?.priceCents, 12500);
    expect(resales[4]?.note, 'charger');
    expect(resales[4]?.kitItems, ['NDS', 'Charger']);

    expect(await loadPartnerRetailSales(db), isEmpty);
    final soldAt = DateTime(2026, 12, 8, 10, 30);
    await savePartnerRetailSale(
      db,
      4,
      PartnerRetailSale(
        priceCents: 9900,
        soldAt: soldAt,
        saleTicketId: 12,
        buyerName: 'Sam',
      ),
    );
    final sales = await loadPartnerRetailSales(db);
    expect(sales[4]?.priceCents, 9900);
    expect(sales[4]?.buyerName, 'Sam');
    expect(sales[4]?.saleTicketId, 12);
    expect(sales[4]?.soldAt, soldAt);
  });

  test('only admins open Partners', () {
    expect(const AppAccess.admin().canOpen('Partners'), isTrue);
    expect(const AppAccess('Front-Desk').canOpen('Partners'), isFalse);
  });
}
