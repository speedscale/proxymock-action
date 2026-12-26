# proxymock replay action

An API can return HTTP 200 and still send the wrong data. In [our test service](test/app/server.js), `GET /items` returns `desk lamp` instead of `lamp` when `BROKEN=1`. The [test workflow](.github/workflows/test.yml) catches that change with the response check below.

The action installs [proxymock](https://proxymock.io), starts `proxymock mock` for the service's outbound calls, starts your service, replays the recording against it, and comments on the pull request with the result. The replay also writes a JUnit report and a job summary, and the results are kept as a workflow artifact.

## Usage

Run `proxymock record` against a known-good build. Review the expected responses and remove sensitive data before you commit the recording. This workflow checks the HTTP status and response body of each replayed request on pull requests. Some fields are skipped: see [How bodies are compared](#how-bodies-are-compared).

```yaml
name: proxymock

on:
  pull_request:

permissions:
  contents: read
  pull-requests: write

jobs:
  replay:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4

      # Build your service here.

      - uses: speedscale/proxymock-action@v1
        with:
          api-key: ${{ secrets.SPEEDSCALE_API_KEY }}
          app-command: ./start-your-service
          app-port: 8080
          fail-if: requests.response-match-pct < 100
```

Add your proxymock API key as the repository secret `SPEEDSCALE_API_KEY`. `proxymock ci init github` writes a similar workflow without the `fail-if` line. Add that line yourself, or a changed body will not fail the job.

## Databases

Most database drivers ignore proxy environment variables, so proxymock answers them on a mapped port. Map a local port to the database the recording was made against, and point the service at that port:

```yaml
      - uses: speedscale/proxymock-action@v1
        with:
          api-key: ${{ secrets.SPEEDSCALE_API_KEY }}
          app-command: DB_PORT=65432 ./server
          mock-args: --map 65432=postgres://localhost:5432
```

Record the same way, with `proxymock record --map 65432=postgres://localhost:5432`. Build the service in an earlier step: the replay gives `app-command` 30 seconds to start listening.

## What fails the job

The built-in `regression` test config fails the job when a request's status code changed, and on the goals the config sets. A response body that changed is reported but does not fail the job by default. Add a gate to fail on it too:

```yaml
      - uses: speedscale/proxymock-action@v1
        with:
          api-key: ${{ secrets.SPEEDSCALE_API_KEY }}
          app-command: ./start-your-service
          fail-if: |
            requests.response-match-pct < 100
            latency.p95 > 250
```

Each line of `fail-if` is one `proxymock replay --fail-if` condition.

[Run the Node.js order example locally](https://speedscale.com/blog/choose-api-regression-test-data/?utm_source=github&utm_medium=referral&utm_campaign=order_regression&utm_content=action_readme#reproduce-the-order-regression-locally) to see why the response check matters. Creating an order still returns HTTP 201 and reading it still returns HTTP 200. Both responses say `pending` where the recording says `created`, so `requests.response-match-pct < 100` fails the replay.

### How bodies are compared

- Values that look generated, such as UUIDs and ISO 8601 timestamps, are not counted as changes.
- When an endpoint is called three or more times, a field whose value differs between those calls is skipped. If you record `/things/1` to `/things/4`, a wrong `name` on one of them can pass. Assert on fields like that in your own tests.
- A sequential ID or an epoch timestamp on an endpoint called once or twice counts as a change, so the job can fail on unchanged code. Run the workflow on a known-good build and look at what it reports before you make it a required check.

See [Replay verdicts](https://docs.speedscale.com/proxymock/guides/replay-verdicts/) for the full rules.

## Browser journeys

Point `browser` at a directory of Playwright journeys to run them against your frontend instead of replaying the recorded requests. A `playwright.config` at the journeys' root is honored. With `mock`, the browser's traffic goes through `proxymock mock`, so the frontend's API calls are answered from the recording:

```yaml
      - uses: speedscale/proxymock-action@v1
        with:
          api-key: ${{ secrets.SPEEDSCALE_API_KEY }}
          in: proxymock/recorded-frontend
          app-command: npm run preview -- --port 4173
          app-port: 4173
          browser: e2e/journeys
          browser-engines: chromium,webkit
          browser-retries: 1
```

The action installs the journeys' npm dependencies and the Playwright browsers the run needs first; set `browser-install: false` if an earlier step already did. A failed journey fails the job, a journey that passed only on a retry is reported flaky, and the traces, screenshots and videos Playwright kept go into the artifact. To split journeys across jobs, give each job its own `browser-shard`, such as `1/4` to `4/4` from a matrix. `browser-engines`, `browser-devices`, `browser-retries`, `browser-fail-on-flaky`, `browser-video` and `browser-shard` need proxymock v2.5.1523 or newer. See [Browser journeys](https://docs.speedscale.com/guides/browser-journeys/) for writing them.

### Preview deployments

To test each pull request's preview deployment instead of starting the app in the job, run the workflow on `deployment_status`. Hosts such as Vercel and Netlify report their previews to GitHub as deployments. When `test-against` and `app-command` are empty, a `deployment_status` run tests the deployment's URL, comments on its pull request, and with `check: true` reports a check named proxymock on the deployed commit:

```yaml
on:
  deployment_status:

permissions:
  contents: read
  pull-requests: write
  checks: write

jobs:
  journeys:
    # previews only, once they are up: never production
    if: >-
      github.event.deployment_status.state == 'success' &&
      github.event.deployment.production_environment != true &&
      !startsWith(github.event.deployment.environment, 'production')
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: speedscale/proxymock-action@v1
        with:
          api-key: ${{ secrets.SPEEDSCALE_API_KEY }}
          browser: e2e/journeys
          mock: false
          check: true
```

The `if` waits for the deployment to be ready and skips production deployments, which would get the recorded requests, writes included, with mocks off; adjust it if your host names production differently. The action also refuses to test a deployment marked production unless `test-against` names it. `mock: false` lets the preview's own backend answer; leave `mock` on to answer the frontend's API calls from the recording. A preview behind deployment protection needs its bypass header, for example `extraHTTPHeaders` in the journeys' `playwright.config` set from a secret in the job's environment. `check` and the pull request lookup need a proxymock release with `proxymock ci check`.

### Run only the affected journeys

With `browser-affected: true`, a pull request runs only the journeys its changes can affect. The summary and the pull request comment list the ones left out and why. It goes by the source files, API calls and pages each journey reached in the newest run where every journey ran and passed. A journey it cannot judge runs, such as a new one, and so does every journey after a change to backend code, unless a rule in `proxymock/browser-change-rules.json` says which calls that code answers. See [Run only the journeys a change can affect](https://docs.speedscale.com/guides/browser-journeys/affected-journeys/).

```yaml
on:
  pull_request:
  push:
    branches: [main]

jobs:
  journeys:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: speedscale/proxymock-action@v1
        with:
          api-key: ${{ secrets.SPEEDSCALE_API_KEY }}
          app-command: npm run dev
          app-port: 5173
          browser: e2e/journeys
          browser-affected: true
```

The action keeps that run in the Actions cache. Run the workflow on your default branch too, as above, so a new pull request has one to go by; a push there always runs every journey. Source files are matched when a dev server such as Vite serves them one by one, so test the dev server rather than a built bundle. The changes are counted from the commit the branch shares with its base, and the action fetches the history when the checkout is shallow. It cannot be combined with `browser-shard`, and it needs a proxymock release that has `proxymock journeys affected`.

### Heal moved elements as a pull request

When a redesign moves a button or link, journeys fail on a locator that no longer finds its element. With `heal: true`, the action runs [`proxymock journeys heal`](https://docs.speedscale.com/guides/browser-journeys/explore-and-heal/) after a failed browser replay. It accepts a new locator only when the journey then passes and makes the same API calls as in the newest run where it passed. The fix comes back as a pull request into the branch that failed, from the branch `proxymock/heal/<branch>`, and a later run updates that pull request instead of opening another.

```yaml
on:
  pull_request:
  push:
    branches: [main]

permissions:
  contents: write
  pull-requests: write

jobs:
  journeys:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: speedscale/proxymock-action@v1
        with:
          api-key: ${{ secrets.SPEEDSCALE_API_KEY }}
          app-command: npm run preview
          app-port: 4173
          browser: e2e/journeys
          heal: true
```

The action keeps each passing run in the Actions cache, and heal compares a failure with the newest one, from the pull request or else its base branch. Run the workflow on your default branch too, as above, so a new pull request has a passing run to compare with. Pull requests opened with the workflow's token do not start workflows themselves; push to the branch or reopen the pull request to run checks on it. `heal` needs a proxymock release that has `proxymock journeys heal --pr`; with an older one, the heal step leaves a warning and the job's result is unchanged.

### Review changed screenshots in a pull request

Journeys that call `toHaveScreenshot` fail when the page no longer matches its baseline image. The summary and the pull request comment list each changed screenshot, and the artifact keeps the expected, actual and diff images under `<out>/browser-artifacts`. With `screenshots-pr: true`, the action also opens a pull request with the images the journeys took as the new baselines, from `proxymock/screenshots/<branch>` into the branch that failed. GitHub shows the old and new image side by side in its changed files. Merging it accepts them; closing it rejects them, and the journeys keep failing until the page is fixed. It needs `contents: write` and `pull-requests: write`, and a proxymock release that has `proxymock journeys screenshots accept --pr`.

## Inputs

| Input | Default | Description |
| --- | --- | --- |
| `api-key` | required | Your proxymock API key. |
| `in` | `proxymock` | Recorded traffic to replay and to answer the dependencies from: the proxymock workspace by default, whose results are left out. |
| `app-command` | | Command that starts your service. Leave empty to replay against a service already running at `test-against`. |
| `app-port` | `8080` | Port your service listens on. |
| `test-against` | `localhost:<app-port>` | Address to replay against. On a `deployment_status` run with no `app-command`, the deployment's URL, unless it is a production deployment. |
| `mock` | `true` | Answer the service's outbound calls from the recording. The service starts once the mock is ready, checked on port 4199. |
| `mock-args` | | More arguments for `proxymock mock`, such as `--map 65432=postgres://localhost:5432`. |
| `test-config` | `regression` | Test config to replay with. |
| `fail-if` | | More gates, one per line. |
| `out` | `proxymock/results/ci` | Directory the replay writes its results to. |
| `junit` | `proxymock-junit.xml` | JUnit report to write. |
| `comment` | `true` | Comment on the pull request with the result. |
| `github-token` | `github.token` | Token the comment is posted with. |
| `webhook-url` | | Slack incoming webhook or JSON webhook to post a failed result to. |
| `upload-artifact` | `true` | Keep the results, the JUnit report and the logs as an artifact. |
| `artifact-name` | `proxymock-replay` | Name of that artifact. |
| `browser` | | Directory of Playwright journeys to run against the frontend instead of the recorded requests. |
| `browser-install` | `true` | Install the journeys' npm dependencies and Playwright browsers first. |
| `browser-engines` | | Browsers to run every journey in, comma separated, such as `chromium,firefox,webkit`. |
| `browser-devices` | | Playwright devices to run every journey on, comma separated, such as `iPhone 15,Pixel 7`. |
| `browser-retries` | journeys' config | Retries for a failed journey; one that passes on a retry is reported flaky. |
| `browser-fail-on-flaky` | `false` | Count a journey that passed only on a retry as failed. |
| `browser-video` | journeys' config | `off`, `on`, `retain-on-failure` or `on-first-retry`. |
| `browser-shard` | | One share of the journeys as `INDEX/TOTAL`, such as `2/4`. |
| `browser-affected` | `false` | On a pull request, run only the journeys its changes can affect, and report the ones left out and why. |
| `browser-args` | | More `proxymock replay` flags, such as `--browser-viewport 1280x720`. |
| `screenshots-pr` | `false` | When journeys fail on a screenshot comparison, open a pull request with the new images as baselines: merge to accept, close to reject. |
| `check` | `false` | Report the result as a check run named proxymock on the tested commit. Needs `checks: write`. |
| `heal` | `false` | When a journey fails because its element moved, open a pull request with the healed locator. Needs `contents: write` and `pull-requests: write`. |
| `version` | latest | proxymock version to install, such as `v2.5.1476`. |
| `working-directory` | `.` | Directory to run in. |

## Outputs

| Output | Description |
| --- | --- |
| `result` | `passed` or `failed`. |
| `exit-code` | `proxymock replay`'s exit code. |
| `summary` | Path of `replay-summary.md`. |
| `summary-json` | Path of `replay-summary.json`, with each failure's stable key and likely cause. |
| `junit` | Path of the JUnit report. |

## Pull requests from forks

A pull request from a fork runs with a read-only token, so the action cannot comment on it. The comment step is skipped with a warning and the job still reports the replay's result. The result is also in the job summary and the artifact.

## Each failure, explained

The results directory holds a failure bundle for each failed request, with the recorded and replayed exchange, the calls the service made to its dependencies while it handled the request, the likely cause and a prompt for a coding agent. See [Failure bundles](https://docs.speedscale.com/proxymock/guides/replay-verdicts/#failure-bundles).

## Versions

Use `@v1` to get the latest stable 1.x action release on each run. To keep the action fixed, use a full tag such as `@v1.3.1`. The action installs the latest proxymock unless `version` names one.

When you publish a stable `v1.x.y` release on GitHub, the **Update v1** workflow moves `v1` forward automatically. To retry a missed update, run **Update v1** from `main` in the Actions tab.

## License

MIT
