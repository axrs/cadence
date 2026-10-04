/// The routes of the shop service.
library;

import 'package:cadence/cadence.dart';

import 'products/create_product_handler.dart';
import 'products/delete_product_handler.dart';
import 'products/export_products_handler.dart';
import 'products/get_product_handler.dart';
import 'products/list_products_handler.dart';
import 'products/search_products_handler.dart';
import 'products/update_product_handler.dart';
import 'refunds/create_refund_handler.dart';
import 'shop_deps.dart';

/// All routes of the shop service, in the sequence of the startup listing.
final shopRoutes = <Route<Object?, ShopDeps>>[
  GetProductHandler.route,
  CreateProductHandler.route,
  UpdateProductHandler.route,
  DeleteProductHandler.route,
  SearchProductsHandler.route,
  ListProductsHandler.route,
  ExportProductsHandler.route,
  CreateRefundHandler.route,
];
