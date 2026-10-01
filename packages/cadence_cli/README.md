# cadence_cli

The cadence command line. It reads `cadence.yaml` at the root of a service, and runs its commands
(`check`, `routes`, `dev`) against the app.

```yaml
# cadence.yaml
app: package:shop_service/app.dart#buildShopApp
roots:
  tooling: package:shop_service/roots.dart#toolingRoot
  dev: package:shop_service/roots.dart#devRoot
```

Status: **pre-release**.
