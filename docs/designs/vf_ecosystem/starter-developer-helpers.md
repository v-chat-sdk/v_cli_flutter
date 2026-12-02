# VF developer helpers

## Approved work

1. Expose the existing owned async state and debounce helpers. Add the optional `vf generate page <name> --pattern async-list` recipe with a replaceable loader, loading, empty and error views, refresh and a generated test.
2. Generate a widget-test harness in `test/support`. Mount the app through its real entry point, accept explicit test modules, bound startup, and unmount the owned runtime after the test.
3. Add a controller-owned save action with synchronous admission, a read-only busy signal, explicit retry and scope cancellation. Keep business validation and feedback in the feature.
4. Restore theme and language through the selected app preferences storage. Preserve first-launch English and the explicit device language choice independently. Support per-run settings where the storage capability is absent.
5. Add the optional `vf generate feedback` utility over an explicitly supplied VF presentation host. Include messages, confirmation and exact loading-dialog cleanup. Update generated guidance so projects can find these helpers.

## Compatibility and acceptance

Version 4 is the new starter with appearance enabled. Keep the recorded version 1–3 starter bytes and historical page recipe identities valid. Theme and translation utilities remain editable. Async list route metadata records its pattern so reviewed maintenance can reconstruct the generated files. The new test harness stays outside the runtime graph. New starters use the existing package constraints.

Run fix, format and analysis in the affected packages. Verify the owned save action, the reviewed CLI preview and apply paths, stock and edited source ownership, and widget behavior in full and minimal generated apps. Verify the new list and appearance flows in a generated Web app using Playwright.
