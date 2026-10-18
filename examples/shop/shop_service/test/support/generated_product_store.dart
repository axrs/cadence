/// The test classes of `ProductStore`, from the generator of `cadence_test_gen`.
///
/// The tests compare the generated `MkProductStore` with the hand-written one in `mk_product_store.dart`. Run
/// `dart run build_runner build` to make the part file again.
@Mk([ProductStore])
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';

part 'generated_product_store.mk.g.dart';
