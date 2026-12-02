# Generator and recipe templates

The author commands create independent, data-only bundles. Their typed inputs, capabilities, targets and effects use the public `package:vf_cli/generator.dart` contract. Existing schema-v1 YAML descriptors remain supported.

```sh
vf generate generator welcome --namespace team --dry-run --json
vf generate recipe security --namespace team --dry-run --json
vf generator validate ./welcome/bundle.json --json
vf generator add ./welcome/bundle.json --dry-run --json
vf generator info team.welcome --json
vf generate use team.welcome --input name=account --dry-run --json
```

Apply saved plans with `vf plan apply <saved-plan> --approve <plan-id>`. A local artifact can also be addressed as `sha256:<hex-digest>@<path>`, which verifies the exact artifact bytes before parsing. Validation and preview read the descriptor and its declared inputs. Recipe plans can propose dependencies. Dependency resolution takes a separate approval.
