import 'package:v_cli_flutter/v_cli_flutter.dart';

typedef CommerceProduct = ({String sku, String nameKey, int cents});

const commerceCatalog = <CommerceProduct>[
  (sku: 'mug', nameKey: 'mug', cents: 1200),
  (sku: 'bag', nameKey: 'bag', cents: 1800),
  (sku: 'notebook', nameKey: 'notebook', cents: 900),
];

final commerceTranslations = TranslationCatalog(
  fallbackLocale: 'en',
  translations: const {
    'en': {
      'catalog': 'Catalog',
      'orders': 'Orders',
      'cart': 'Cart',
      'mug': 'Stoneware mug',
      'bag': 'Canvas bag',
      'notebook': 'Notebook',
      'signIn': 'Use demo account',
      'signOut': 'Sign out',
      'checkout': 'Place demo order',
      'empty': 'No orders yet',
      'online': 'Online',
      'offline': 'Offline',
      'queued': 'queued',
      'add': 'Add',
      'favorite': 'Favorite',
    },
    'ar': {
      'catalog': 'المنتجات',
      'orders': 'الطلبات',
      'cart': 'السلة',
      'mug': 'كوب خزفي',
      'bag': 'حقيبة قماشية',
      'notebook': 'دفتر',
      'signIn': 'استخدام الحساب التجريبي',
      'signOut': 'تسجيل الخروج',
      'checkout': 'إرسال طلب تجريبي',
      'empty': 'لا توجد طلبات',
      'online': 'متصل',
      'offline': 'غير متصل',
      'queued': 'قيد الانتظار',
      'add': 'إضافة',
      'favorite': 'مفضلة',
    },
  },
);
