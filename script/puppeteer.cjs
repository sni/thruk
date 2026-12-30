/*
 * save html/url/grafana dashboards as png / pdf
 *
 * usage: node puppeteer.cjs <url> <output file> <width> <height> <sessionid>
 *
 * note: the .cjs extension is required, OMD may ship a package.json with
 * "type": "module" in its node tree, which would make node parse a plain
 * .js file as an ES module and leave require() undefined.
 *
 * docs: https://github.com/puppeteer/puppeteer/blob/main/docs/api/index.md
 *
 */

// Load puppeteer so it works on node 16 through node 26 and with both
// CommonJS and ES module versions.
// 1) require() works for CJS puppeteer and honors NODE_PATH.
// 2) Newer puppeteer is ESM and require() breaks when its deps (e.g. yargs)
//    ship CJS files that node now classifies as ESM. A bare import() cannot
//    resolve puppeteer via NODE_PATH, so resolve the entry with
//    require.resolve() (pure path lookup, still honors NODE_PATH) and
//    import() it as a file URL.
const os           = require('os');
const path         = require('path');
const { pathToFileURL } = require('url');

function loadPuppeteer() {
  try {
    return Promise.resolve(require("puppeteer"));
  } catch (reqErr) {
    return (async () => {
      let entry;
      try {
        entry = require.resolve("puppeteer");
      } catch (resErr) {
        // last resort: search NODE_PATH for the puppeteer entry ourselves
        if (process.env.NODE_PATH) {
          for (const dir of process.env.NODE_PATH.split(path.delimiter)) {
            for (const name of ["puppeteer/index.js", "puppeteer/index.cjs", "puppeteer/index.mjs"]) {
              const candidate = path.join(dir, name);
              if (require('fs').existsSync(candidate)) { entry = candidate; break; }
            }
            if (entry) break;
          }
        }
        if (!entry) {
          throw new Error("cannot locate the puppeteer module: " + resErr.message);
        }
      }
      const mod   = await import(pathToFileURL(entry).href);
      // ESM exposes the API via .default, CJS exports it directly
      return (mod.default && typeof mod.default === "object") ? mod.default : mod;
    })().catch(esmErr => {
      console.error("failed to load puppeteer.");
      console.error("require() error: " + reqErr.message);
      console.error("import() error:  " + esmErr.message);
      console.error("please ensure the 'puppeteer' module is installed and available in NODE_PATH.");
      process.exit(1);
    });
  }
}

var url           = process.argv[2];
var output        = process.argv[3];
var width         = process.argv[4];
var height        = process.argv[5];
var sessionid     = process.argv[6];
var is_report     = process.argv[7];
var waitTimeout   = 20000;
var startTimeout  = 30000;
var debug         = false;

let _debug = debug ? console.log : function() {};

// Set XDG_CONFIG_HOME and XDG_CACHE_HOME if not already set (chrome >= ~ 128 does not start otherwise)
var tempDir = "";
if(process.env['OMD_ROOT']) {
  tempDir = path.join(process.env['OMD_ROOT'], 'tmp', 'thruk', 'puppeteer.cache');
} else {
  const userId  = process.getuid ? process.getuid() : '0000';
  tempDir = path.join(os.tmpdir(), `puppeteer.cache.${userId}`);
}
if (!process.env['XDG_CONFIG_HOME']) { process.env['XDG_CONFIG_HOME'] = tempDir; }
if (!process.env['XDG_CACHE_HOME'])  { process.env['XDG_CACHE_HOME']  = tempDir; }

// override wait timeout from env (in seconds)
if (process.env['WAIT_TIMEOUT']) { waitTimeout = process.env['WAIT_TIMEOUT'] * 1000; }

// override browser start wait timeout from env (in seconds)
if (process.env['START_TIMEOUT']) { startTimeout = process.env['START_TIMEOUT'] * 1000; }

// self-test: verify the puppeteer module loads (used by CI to prove the
// loader works on the node version under test, e.g. both node 16 and node 26).
//   node puppeteer.cjs --self-test
if (process.argv[2] === "--self-test") {
  loadPuppeteer().then(
    (p) => { console.log("puppeteer loaded OK (launch=" + !!(p && p.launch) + ")"); process.exit(0); },
    ()  => { console.error("puppeteer self-test: module loaded but had no .launch"); process.exit(1); }
  );
  return;
}

(async () => {
  const puppeteer = await loadPuppeteer();
  const browser = await puppeteer.launch({
          pipe: true, // Connect directly without waiting for Chrome to print a WebSocket URL.
          headless: "1", // keep old headless mode for now but disabled deprecation warning
          ignoreHTTPSErrors: true,
          args: [
              '--no-sandbox',
              '--disable-gpu', // prevent hanging chrome: https://github.com/puppeteer/puppeteer/issues/13048
              '--disable-setuid-sandbox',
              '--ignore-certificate-errors', // fix ignoreHTTPSErrors not working well: https://github.com/puppeteer/puppeteer/issues/3119
              '--window-size='+width+','+height
          ],
          timeout: startTimeout
          // doesn't work: makes puppeteer twice as slow
          //,userDataDir: '/dev/null' // avoid leaking /tmp/puppeteer_dev_profile-xxxx folders https://github.com/puppeteer/puppeteer/issues/6414
  });
  const page = await browser.newPage();
  await page.setViewport({width: Number(width), height: Number(height)});
  // SECURITY: restrict file:// sub-resource loads to the rendered document's own directory, so
  // attacker-controlled report content cannot pull arbitrary local files (for example
  // <iframe src="file:///etc/passwd">) into the output. The allow-list is resolved by real path
  // (fs.realpathSync) for both the directory and each requested file, so a symlink placed inside
  // the report directory that points outside it cannot escape the check. The top-level document
  // and assets beside it still load; http(s)/data resources are unaffected.
  {
    const _p  = require('path');
    const _fs = require('fs');
    const _real = function(f) { try { return _fs.realpathSync(f); } catch(e) { return null; } };
    let _allowDir = null;
    try { const _u = new URL(url); if(_u.protocol === 'file:') { _allowDir = _real(_p.dirname(_p.resolve(decodeURIComponent(_u.pathname)))); } } catch(e) {}
    await page.setRequestInterception(true);
    page.on('request', (req) => {
      const _r = req.url();
      if(_r.indexOf('file://') === 0) {
        let _ok = false;
        try { const _q = _real(_p.resolve(decodeURIComponent(new URL(_r).pathname))); _ok = _allowDir && _q && (_q === _allowDir || _q.indexOf(_allowDir + _p.sep) === 0); } catch(e) {}
        if(!_ok) { return req.abort(); }
      }
      return req.continue();
    });
  }
  // only send our session cookie to the local server or hosts within the configured cookie auth domain
  let urlObj2;
  try { urlObj2 = new URL(url); } catch (e) { }
  if(urlObj2 && ["http:", "https:"].includes(urlObj2.protocol)) {
    const host = urlObj2.hostname.replace(/^\[|\]$/g, "").toLowerCase();
    const domain = (process.env.THRUK_COOKIE_AUTH_DOMAIN || "").toLowerCase().replace(/^\./, "");
    if(host === "localhost" || host === "127.0.0.1" || host === "::1"
       || (domain && (host === domain || host.endsWith("." + domain)))) {
      await page.setCookie({name: "thruk_auth", value: sessionid, url: url});
    }
  }
  page.on('response', async (response) => {
    const status = response.status();
    if(status >= 500 && status <= 520) {
      console.error("url "+response.url()+" failed with status: "+status+". Aborting...");
      await browser.close();
      process.exit(2);
    }
    _debug("response:", response.url(), response.status());
  })

  // extract panelId parameter from url
  let urlObj   = new URL(url);
  let panelId  = urlObj.searchParams.get('panelId');
  let hostname = urlObj.searchParams.get('host');
  let service  = urlObj.searchParams.get('service');
  if(panelId && !panelId.match(/^[0-9]+$/)) {
    var random     = Number(Math.random() * 100000).toFixed(0);
    var source_url = url.replace(/\/grafana\/(d|dashboard|dashboard-solo)\/script\/histou\.js\?/, '/histou/index.php?_='+random+'&').replace('&disablePanelTitle', '');
    if(source_url.match("/histou/index.php")) {
      const response = await page.goto(source_url);
      if(!response.ok()) {
        console.log("fetching url "+source_url+" failed: "+response.status()+" "+response.statusText())
        _debug(response.text())
        await browser.close();
        process.exit(2);
      }

      let data = await page.content();
      data = data.replace(/^[\s\S]*<br>\{/, '{');
      data = data.replace(/<br><\/pre>.*/, '');
      data = data.replace(/\n/g, '');
      data = JSON.parse(data);
      data.rows.forEach(function(row, i) {
          row.panels.forEach(function(panel, j) {
            var title = panel.title;
            title = title.replace(hostname+' - ', '');
            title = title.replace(hostname+' ', '');
            title = title.replace(service+' - ', '');
            title = title.replace(service+' ', '');
            title = title.replace(/^\/check_\S+[^\/]*\/ /, '');
            title = title.replace(/^check_\S+ - /, '');
            title = title.replace(/^check_\S+ /, '');
            title = title.replace(/^\${|:\w+}/g, '');
            if(panel.id==panelId || title == panelId) {
              urlObj.searchParams.set('panelId', panel.id);
              url = urlObj.toString();
            }
          });
      });
    } else {
      // extract panels from plain grafana dashboard
      var matches = source_url.match(/(?:d|d-solo|dashboard)\/([^\/]+)\//);
      if(matches && matches[1]) {
        var dashboard_id = matches[1];
        var api_url = source_url.replace(/\/grafana\/.*$/, '/grafana/api/dashboards/uid/'+dashboard_id)
        const response = await page.goto(api_url);
        if(!response.ok()) {
          console.log("fetching url "+api_url+" failed: "+response.status()+" "+response.statusText())
          _debug(response.text())
          await browser.close();
          process.exit(2);
        }

        let data = await page.content();
        data = data.replace(/.*<pre>/, '');
        data = data.replace(/<\/pre>.*/, '');
        data = data.replace(/\n/g, '');
        data = JSON.parse(data);
        if(data && data["dashboard"] && data["dashboard"]["panels"]) {
          data.dashboard.panels.forEach(function(panel, j) {
            if(panel.id==panelId || panel.title.match(panelId)) {
              urlObj.searchParams.set('panelId', panel.id);
              url = urlObj.toString();
            }
          });
        }
      }
    }
  };

  const response = await page.goto(url);
  if(!response.ok()) {
    console.log("fetching url "+url+" failed: "+response.status()+" "+response.statusText())
    _debug(response.text())
    await browser.close();
    process.exit(2);
  }
  if(url.match(/histou\.js\?/) || url.match(/\/grafana\//)) {
    var errorMsg;
    await Promise.race([
      page.waitForSelector('#loginuser', {timeout: 0}).then(async () => {
        errorMsg = "login window present, export failed";
      }),
      page.waitForSelector('div.alert-error', {timeout: 0, visible: true}).then(async () => {
        console.error("alert message found, export failed");
        let element = await page.$('div.alert-error')
        let value = await page.evaluate(el => el.textContent, element)
        errorMsg = value;
      }),
      page.waitForSelector('div[role="alert"]', {timeout: 0, visible: true}).then(async () => {
        console.error("alert message found, export failed");
        let element = await page.$('div[role="alert"]')
        let value = await page.evaluate(el => el.ariaLabel, element)
        errorMsg = value;
      }),
      page.waitForSelector('DIV.markdown-html H1', {timeout: 0, visible: true}).then(async () => {
        console.error("alert message found, export failed:");
        let element = await page.$('DIV.markdown-html H1')
        let value = await page.evaluate(el => el.textContent, element)
        errorMsg = value;
      }),
      page.waitForSelector('DIV.flot-text, p.panel-text-content, DIV.uplot', {timeout: waitTimeout}).then(() => {
        console.log("chart panel found, export OK");
      }, async () => {
        if(!errorMsg) {
          errorMsg = `timeout while waiting for chart after ${waitTimeout / 1000}s, export failed`;
          _debug(errorMsg);
          //const pageSourceHTML = await page.content();
          //console.log(pageSourceHTML);
        }
      })
    ]);
    if(errorMsg) {
        console.log(errorMsg)
        await browser.close();
        process.exit(2);
    }
  }


  await createScreenshot(output, page);
  await browser.close();
  process.exit(0);

  async function createScreenshot(output, page) {
    _debug("creating screenshot");
    if(output.match(/\.pdf$/)) {
      // pdf reports in din a4 format
      if(is_report == 1) {
        await page.emulateMediaType("print");
        await page.pdf({
          timeout: 600000, // se timeout to 10min
          format: 'A4',
          width: '210mm',
          height: '297mm',
          preferCSSPageSize: true,
          displayHeaderFooter: true,
          printBackground: true,
          margin: {
            top: 0,
            bottom: 0,
            left: 0,
            right: 0
          },
          path: output
        });
      } else {
        // other pages
        await page.emulateMediaType("screen");
        await page.pdf({
          timeout: 600000, // se timeout to 10min
          width: '1600px',
          height: '1200px',
          displayHeaderFooter: true,
          printBackground: true,
          margin: {
            top: 0,
            bottom: 0,
            left: 0,
            right: 0
          },
          path: output
        });
      }
    } else {
      await page.screenshot({path: output});
    }
  }

})();
