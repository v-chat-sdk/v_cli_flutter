# VF Commerce

VF Commerce is a runnable Flutter Web reference for VF's public full composition. It uses a three-item catalog, two synthetic demo accounts, favorites, a cart, protected order history, and English and Arabic with right-to-left layout. Theme and language are saved between launches. The catalog illustrations are bundled assets passed to the public `VPlatformFile.fromAssets` and `VPlatformImageBuilder` APIs in `lib/app/commerce_product_image.dart`.

The demo uses an in-process server model. It makes no payment, account, or third-party API calls. The normal data store uses IndexedDB and Web Locks on Web and SQLite when embedded in a native Flutter host with qualified local linkage. The secure credential backend is disabled. The demo persists only the selected synthetic identity and generation namespace for same-session recovery. A switch from A to B and back retires both previous generations and discards their journals. Checkout applies a direct result after the cart has synced and requires an online connection.

## Run the Web example

Use Flutter 3.50.0 and Dart 3.14.0. The app declares version constraints and needs actual VF sources. When the VF packages are unpublished, use the framework checkout's Pub workspace or stage them for standalone development with `compatibility_tests/standalone_cli/stage_local_sources.dart`. In a separate standalone verification copy, use temporary `pubspec_overrides.yaml` entries for `v_cli_flutter`, `vf_contracts`, `vf_core`, and `vf_storage` pointing at the staged closure. The checked-in example uses normal version constraints.

After resolving the selected dependency graph, run this command in the app directory for a loopback preview with local Flutter engine assets.

```sh
flutter --no-version-check run -d web-server --debug --no-pub \
  --no-web-resources-cdn --web-hostname=127.0.0.1 --web-port=8441 \
  --dart-define-from-file=config/.env.dev \
  --dart-define=VF_WEB_ORIGIN=http://127.0.0.1:8441
```

The public environment definitions in `vf.yaml` and `config/.env.*` declare dev, staging, and prod. Managed VF launches use the declared environment's loopback hostname. The built-in defaults are `127.0.0.1` for dev, `localhost` for staging, and `::1` for prod. Use the same hostname and port for each step of a browser restart. The Commerce runtime reads `VF_ENV`, derives a demo store name as `vf-commerce-<env>`, and uses `https://commerce.example.invalid` as its inert API URL. It disables runtime inspection and MCP in prod.

## Follow the acceptance journey

1. Open the catalog as a guest and try Orders. The route guard returns to the catalog.
2. Use demo account A, turn Online off, add the stoneware mug, and favorite it. The cart shows one item and two queued operations. Checkout reports that it needs an online connection.
3. Switch to Arabic and dark theme. Reload the same origin. Verify RTL, theme, cart, and queued operations are restored.
4. Turn Online on and wait for the queue to drain. Place the demo order and open Orders. With these exact two queued mutations, order 3 contains one item.
5. Go back to the catalog, switch to B, and then return to A. Both accounts start with a fresh cart, journal, and order history.

`test/framework_journey_test.dart` reopens the real SQLite journal, verifies exactly-once replay and online-only checkout, and checks A → B → A retirement. `test/session_retirement_journey_test.dart` holds a loopback HTTP response across the switch and verifies route, controller and subscription disposal and stale-result fencing. `test/catalog_images_test.dart` checks the real catalog's bundled assets and decodes each file.

## Verify the cold offline shell

For the framework's offline acceptance lane, build a fresh local artifact in a disposable verification copy.

```sh
flutter --no-version-check build web --release --no-pub \
  --no-web-resources-cdn --pwa-strategy=none
```

Set `VF_CHECKOUT` to the absolute framework checkout and invoke its canonical preparer against the compiled directory.

```sh
dart --packages="$VF_CHECKOUT/.dart_tool/package_config.json" \
  "$VF_CHECKOUT/integration_tests/vf1/prepare_commerce_offline_web.dart" \
  build/web
```

Serve the prepared artifact on a fixed loopback origin. Allow the worker to take control, turn the fixture offline, accept a cart change, and stop the origin. A full browser-process restart needs the same persistent automation profile. Reopen the identical URL and verify both the shell and the same-account journal, then restore the origin and reconnect the fixture. The worker caches compiled shell files, Flutter engine, fonts, and static product images. It does not cache API data; the journal stays in IndexedDB.

Roboto is bundled by the generated Web scaffold. Commerce bundles unmodified Noto Sans Arabic for offline Arabic labels. The [SIL Open Font License](assets/fonts/OFL-NotoSansArabic.txt) is included. The font comes from [Google Fonts at the recorded source revision](https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/notosansarabic).
