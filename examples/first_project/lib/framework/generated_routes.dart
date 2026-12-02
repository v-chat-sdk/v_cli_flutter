import 'package:v_cli_flutter/v_cli_flutter.dart' show VfRouteDefinition;

import '../features/startup/splash_route.dart' as route0;
import '../features/auth/login_route.dart' as route1;
import '../features/auth/register_route.dart' as route2;
import '../features/home/app_home_route.dart' as route3;

List<VfRouteDefinition> vfGeneratedRoutes() => [
  // vf-route-v1 {"sourcePath":"lib/features/startup/splash_route.dart","symbol":"SplashRoute","id":"splash","path":"/splash","codec":"none","feature":"startup","bindingKey":"splash.controller","declarationSha256":"1f3161f20eb8f7fbad9b8757867cd27629c826b886e60ff550f140269a2f9331"}
  route0.SplashRoute.definition,
  // vf-route-v1 {"sourcePath":"lib/features/auth/login_route.dart","symbol":"LoginRoute","id":"login","path":"/login","codec":"none","feature":"auth","bindingKey":"login.controller","declarationSha256":"62d89b2ac3a2a4e964f96e5129e8df857200f84894e0c9f3a851acbeb172a76a"}
  route1.LoginRoute.definition,
  // vf-route-v1 {"sourcePath":"lib/features/auth/register_route.dart","symbol":"RegisterRoute","id":"register","path":"/register","codec":"none","feature":"auth","bindingKey":"register.controller","declarationSha256":"eea6b51c71e66ebd5f4ee658dcb3a9d7a38c0399c58ffffdef4a3a78dd1106a3"}
  route2.RegisterRoute.definition,
  // vf-route-v1 {"sourcePath":"lib/features/home/app_home_route.dart","symbol":"AppHomeRoute","id":"app_home","path":"/home","codec":"none","feature":"home","bindingKey":"app_home.controller","declarationSha256":"8faa6a4efcd69ccc02f6edc5c0c92bafd48be440b24c2dd2c5e356cbdd9126c7"}
  route3.AppHomeRoute.definition,
];
