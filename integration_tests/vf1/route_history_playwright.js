async (page) => {
  const detailPath = '/accounts/amy/items/42?tag=x&tag=y';
  const origin = new URL(page.url()).origin;
  const observations = [];

  const check = (condition, message) => {
    if (!condition) throw new Error(message);
  };
  const read = () => page.evaluate(() => ({
    ...JSON.parse(window.vfHistoryProbe()),
    path: location.hash.slice(1) || '/',
    historyState: history.state,
  }));
  const matching = (state, kind, name) => state.events.filter(
    (event) => event.kind === kind && (name === undefined || event.name === name),
  );
  const ready = (state, name) => matching(state, 'ready', name).at(-1);
  const click = (name) => page.getByRole('button', {name, exact: true}).click();
  const at = async (path, route, kind, name, count = 1) => {
    await page.waitForFunction(({path, route, kind, name, count}) => {
      if (!window.vfHistoryProbe || (location.hash.slice(1) || '/') !== path) {
        return false;
      }
      const state = JSON.parse(window.vfHistoryProbe());
      return state.route === route && (!kind || state.events.filter(
        (event) => event.kind === kind && (!name || event.name === name),
      ).length >= count);
    }, {path, route, kind, name, count}, {timeout: 8000});
    return read();
  };
  const shown = async (title) => {
    await page.getByRole('heading', {name: title, exact: true}).waitFor({state: 'visible', timeout: 5000});
  };
  const cleanup = (state, owned) => {
    const disposed = state.events.filter(
      (event) => event.kind === 'disposed' && event.controller === owned.controller,
    );
    check(disposed.length === 1, 'The exact controller must dispose once');
    check(
      !state.scopes.some((scope) => scope.scopeId === owned.scope),
      'The exact entry scope must detach',
    );
  };
  const record = (step, state, controller) => observations.push({
    step,
    url: state.path,
    route: state.route,
    entry: controller?.entry ?? null,
    controller: controller?.controller ?? null,
    scope: controller?.scope ?? null,
  });

  const coldUrl = origin + '/?vf_history_probe=1#' + detailPath;
  if (page.url() === coldUrl) {
    await page.reload();
  } else {
    await page.goto(coldUrl);
  }
  const cold = await at(detailPath, 'item', 'ready', 'item');
  const first = ready(cold, 'item');
  await shown('item controller ' + first.controller);
  check(matching(cold, 'bound').map((event) => event.name).join(',') === 'account,item',
    'Cold URL must bind its ancestor before its child');
  const guard = cold.events.findIndex((event) => event.kind === 'guard'
    && event.chain.join(',') === 'account,item');
  check(guard >= 0 && guard < cold.events.findIndex((event) => event.kind === 'bound'),
    'The full ancestor chain must be authorized before binding');
  check(first.account === '/accounts/amy' && first.tags.join(',') === 'x,y',
    'Child must resolve its ancestor binding and repeated query values');
  check(cold.scopes.some((scope) => scope.scopeId === first.parentScope),
    'The exact parent scope must be attached');
  record('cold-nested', cold, first);

  await click('Go home');
  const home = await at('/', 'home', 'accountReleased');
  await shown('Home');
  cleanup(home, first);
  check(home.events.findIndex((event) => event.kind === 'disposed'
    && event.controller === first.controller)
    < home.events.findIndex((event) => event.kind === 'accountReleased'),
    'The child controller must dispose before releasing the ancestor');
  check(!home.scopes.some((scope) => scope.scopeId === first.parentScope),
    'Ancestor scope must detach after leaving the branch');
  record('leave-cold-branch', home);

  await page.goBack();
  const back = await at(detailPath, 'item', 'ready', 'item', 2);
  const second = ready(back, 'item');
  await shown('item controller ' + second.controller);
  check(second.entry !== first.entry && second.controller !== first.controller,
    'Back must initialize a fresh child entry and controller');
  record('browser-back', back, second);

  await page.goForward();
  const forward = await at('/', 'home', 'accountReleased', undefined, 2);
  await shown('Home');
  cleanup(forward, second);
  record('browser-forward', forward);

  await click('Open detail');
  const base = await at(detailPath, 'item', 'ready', 'item', 3);
  const third = ready(base, 'item');
  await shown('item controller ' + third.controller);
  record('open-history-base', base, third);

  await click('Push transient');
  const one = await at(detailPath, 'transient', 'ready', 'transient');
  const lower = ready(one, 'transient');
  await shown('transient controller ' + lower.controller);
  record('first-url-neutral-push', one, lower);

  await click('Push transient');
  const two = await at(detailPath, 'transient', 'ready', 'transient', 2);
  const upper = ready(two, 'transient');
  await shown('transient controller ' + upper.controller);
  check(lower.entry !== upper.entry && lower.controller !== upper.controller,
    'Same-URI pushes must have distinct entries and controllers');
  check(JSON.stringify(two.historyState) === JSON.stringify(base.historyState)
    && two.historyState?.state?.vf === 1,
  'Transient entries must leave the browser history state URL-only');
  check(matching(two, 'settled').length === 0, 'Neither pending result may settle early');
  record('second-url-neutral-push', two, upper);

  await page.goBack();
  const displaced = await at('/', 'home', 'disposed', 'transient', 2);
  await shown('Home');
  const outcomes = matching(displaced, 'settled');
  check(outcomes.length === 2, 'History must settle both exact pending pushes');
  for (const [index, owner] of [lower, upper].entries()) {
    const found = outcomes.filter((event) => event.request === index + 1);
    check(found.length === 1 && found[0].entry === owner.entry
      && found[0].reason === 'historyRemoved' && found[0].value === null
      && found[0].failed === false,
    'The exact displaced result must settle once with historyRemoved');
    cleanup(displaced, owner);
  }
  record('browser-back-displaces-both-pushes', displaced);

  await page.goForward();
  const restored = await at(detailPath, 'item', 'ready', 'item', 4);
  const fourth = ready(restored, 'item');
  await shown('item controller ' + fourth.controller);
  check(fourth.entry !== third.entry && fourth.controller !== third.controller,
    'Forward must restore the address as a fresh entry');
  check(matching(restored, 'ready', 'transient').length === 2
    && matching(restored, 'settled').length === 2,
  'Forward must not restore transient controllers or settle old promises again');
  record('browser-forward-restores-only-address', restored, fourth);

  await click('Replace with settings');
  const replaced = await at('/settings', 'settings', 'disposed', 'item', 4);
  await shown('Settings');
  cleanup(replaced, fourth);
  record('addressable-replace', replaced);
  await page.goBack();
  await shown('Home');
  record('back-skips-replaced-address', await at('/', 'home'));
  await page.goForward();
  await shown('Settings');
  record('forward-restores-replacement', await at('/settings', 'settings'));
  await page.reload();
  await shown('Settings');
  record('reload-rederives-address', await at('/settings', 'settings'));

  return {observations, outcomes, nestedAncestorBeforeChild: true, childBeforeAncestorCleanup: true};
}
