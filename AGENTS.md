# Thruk Monitoring WebUI

This is a web interface written in perl (using the Plack framework not Catalyst).

- It can be installed standalone but mostly used in an OMD site.
- Supports Naemon, Nagios compatible monitoring cores via the livestatus API.
- Documentation is in the `docs` folder and is merged into the thruk.org page.
- Test files are in the `t` folder and there are end-to-end tests in `t/scenarios/`.
- Perl code is in `lib/Thruk` (controllers in `lib/Thruk/Controller`, views in `lib/Thruk/Views`).
- Static assets live in `root` (web root), `themes` (styles), `templates` (HTML) and `ssi` (SSI includes).
- Plugins follow the same layout and are located in `plugins/plugins-available` enabled by a symlink.
- Most tests require a configured backend in a `thruk_local.conf`.
- After changes in the `themes` folder, update css and themes with `make themes`.

## Rules

- Do not create additional Markdown files unless explicitly requested.
- Do not add additional dependencies unless really required.
- Keep comments short. Do not comment the obvious; only comment exceptional non-obvious things.
- Avoid duplicate code.
- Do not add unnecessary tests.
- Follow clean code principles; avoid bad practices like `goto`.
- Documentation, comments and general text must follow STE80 style (80% of the way to ASD-STE100).
- Do not invent Fake packages for Tests. That's usually not required.
- Keep code style to match existing files.
- file and io related helpers are in Thruk::Utils::IO
- date and other helpers are in Thruk::Utils or Thruk::Utils::Filter
- prefer existing helper functions over adding new ones
- new actions implemented must use the REST API

## Changelog

- Add an entry in `Changes` for every GitHub issue fix, security advisory fix, and other significant user-facing change. Include each applicable issue number or advisory ID.
- Use the `next:` section. Create it if it is missing.
- Choose optional appropriate category, usually the plugin name or `Security`.
- Focus on what changes for users.
- Keep each entry to one line when possible.

## Testing

### When to write a test
- Test behavior: logic, conditions, data transformations, user interactions, emitted events, error and edge cases.
- Before writing a test, name the bug it would catch. If you can't, don't write it.
- No test is a valid outcome for purely presentational changes.
- Prefer extending existing tests.
- Prefer tests with a fixed plan. Use `done_testing` only if the number of tests changes dynamically.

### Do not write tests that
- only check that a component or an element exists
- assert static text, CSS classes or markup structure
- only verify that a mock returns what it was told to return

### Integrity
- For bug fixes, first write a test that fails, then fix the bug.
- For new tests, confirm they fail when the logic is broken.
- Never weaken, skip or delete a failing test to get a green run.
  If you think the test is wrong, say why and ask.

### Done
- The change is done when `make quicktest` passes.

