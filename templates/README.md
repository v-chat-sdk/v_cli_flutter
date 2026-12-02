# Template specifications

The built-in `vf.feature_first` layout remains the default. Independent templates declare a feature directory below `lib` and its matching test directory. A template may supply a home widget at `lib/<featureRoot>/home/home_page.dart` through a public `vfTemplateHome()` function.

```sh
vf generate template storefront --namespace team --feature-root src/areas --dry-run --json
vf template validate ./storefront/bundle.json --json
vf template add ./storefront/bundle.json --dry-run --json
vf template info team.storefront --json
vf create marketplace --template team.storefront --platforms web --non-interactive
```

Apply the saved generation and installation plans with `vf plan apply <saved-plan> --approve <plan-id>` before using their results. Run create from the installation root. The generated app retains the exact selected template and uses its layout for later connected generation. The installed template can be inspected without generating files. Removing a template selected by the app is refused.

The bundle is versioned data with explicit targets, required capabilities, and bounded text files. Template authoring and review do not run the supplied Dart. The app compiles the chosen home widget through Flutter when you choose to run it.
