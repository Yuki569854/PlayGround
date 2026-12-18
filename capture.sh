#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

: "${CAPTURE_URL:?Set CAPTURE_URL}" 
: "${CAPTURE_DIR:?Set CAPTURE_DIR}"

/usr/bin/time -p mkdir -p "$CAPTURE_DIR"

if [[ ! -d node_modules ]]; then
  /usr/bin/time -p npm ci
fi

/usr/bin/time -p node - "$CAPTURE_URL" "$CAPTURE_DIR" <<'JS'
const fs = require('fs');
const path = require('path');
const os = require('os');

(async () => {
  const url = process.argv[2];
  const output = process.argv[3];
  fs.mkdirSync(output, { recursive: true });

  const runtime = path.join(process.env.HOME, '.local/share/omgithub-playwright');
  let chromium;
  try {
    ({ chromium } = require(path.join(runtime, 'node_modules/playwright')));
  } catch (_) {
    try { ({ chromium } = require('playwright')); }
    catch (error) {
      console.error(error);
      process.exit(75);
    }
  }

  let browser;
  const transient = (error) => {
    console.error(error && error.stack ? error.stack : error);
    process.exitCode = 75;
  };

  try {
    const configPath = path.join(runtime, process.platform === 'darwin' ? 'metal.json' : 'linux.json');
    const config = fs.existsSync(configPath) ? JSON.parse(fs.readFileSync(configPath, 'utf8')) : {};
    if (process.platform === 'linux' && fs.existsSync(path.join(runtime, 'display'))) {
      process.env.DISPLAY ||= ':' + fs.readFileSync(path.join(runtime, 'display'), 'utf8').trim();
    }

    browser = await chromium.launch({ ...(config.browser?.launchOptions || {}), timeout: 30000 });

    for (const [name, width, height] of [['desktop', 1440, 900], ['mobile', 390, 844]]) {
      const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: 1 });
      page.setDefaultTimeout(30000);
      const pageErrors = [];
      const responseFailures = [];
      page.on('pageerror', error => pageErrors.push(error.message));
      page.on('response', response => {
        if (response.status() >= 400) {
          try {
            if (new URL(response.url()).origin === new URL(url).origin) {
              responseFailures.push(`HTTP ${response.status()}: ${response.url()}`);
            }
          } catch (_) {}
        }
      });

      let response;
      try {
        response = await page.goto(url, { waitUntil: 'load', timeout: 45000 });
      } catch (error) {
        transient(error);
        await page.close().catch(() => {});
        break;
      }

      if (!response || !response.ok()) {
        const status = response ? response.status() : 0;
        const error = new Error(`Preview returned HTTP ${status}`);
        if (!response || [408, 429, 500, 502, 503, 504].includes(status)) transient(error);
        else console.error(error);
        await page.close().catch(() => {});
        break;
      }

      await page.locator('body').waitFor({ state: 'visible', timeout: 30000 });
      await page.waitForFunction(() => document.fonts.status === 'loaded', null, { timeout: 30000 }).catch(() => {});
      await page.waitForTimeout(1200);

      await page.screenshot({ path: path.join(output, `final-${name}.png`), timeout: 30000, fullPage: true });

      if (pageErrors.length || responseFailures.length) {
        console.error(`Rendering defects (${name}): ${[...pageErrors, ...responseFailures].join('; ')}`);
        process.exitCode = 1;
      }
      await page.close();
    }
  } catch (error) {
    const transientNames = new Set(['TimeoutError', 'net::ERR_CONNECTION_REFUSED', 'net::ERR_TIMED_OUT', 'net::ERR_NAME_NOT_RESOLVED']);
    if (error && (error.name === 'TimeoutError' || transientNames.has(error.code))) {
      console.error(error);
      process.exitCode = 75;
    } else {
      console.error(error && error.stack ? error.stack : error);
      process.exitCode = 1;
    }
  } finally {
    if (browser) {
      await browser.close().catch(error => {
        console.error(error);
        process.exitCode ||= 75;
      });
    }
  }
})();
JS

for image in final-desktop.png final-mobile.png; do
  if [[ ! -s "$CAPTURE_DIR/$image" ]]; then
    echo "Capture rendering defect: missing or empty $image" >&2
    exit 1
  fi
done
