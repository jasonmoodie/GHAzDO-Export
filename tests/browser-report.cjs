'use strict';
const assert = require('node:assert/strict');
const path = require('node:path');
const { pathToFileURL } = require('node:url');
const [modulePath, executablePath, complete, partial, empty, volume, partialEmpty, closed] = process.argv.slice(2);
const { chromium } = require(modulePath);
const pages = ['security-overview.html','alerts.html','alert-trends.html','autofix-usage.html'];

(async () => {
    const browser = await chromium.launch({
        headless: true,
        ...(executablePath === '--default' ? {} : { executablePath })
    });
    try {
        const context = await browser.newContext({ offline: true });
        const page = await context.newPage();
        const errors = [], externalRequests = [];
        page.on('pageerror', error => errors.push(error.message));
        page.on('console', message => { if (message.type() === 'error') errors.push(message.text()); });
        page.on('request', request => { if (/^https?:/.test(request.url())) externalRequests.push(request.url()); });
        const open = async (directory, file = 'alerts.html') => {
            await page.goto(pathToFileURL(path.join(directory, file)).href);
            await page.locator('#filter-summary').filter({ hasText: 'matching' }).waitFor();
        };
        const metrics = () => page.locator('#kpis strong').allTextContents();
        const rowCount = () => page.locator('#alerts tr').count();
        const select = (id, value) => page.locator(`#${id}`).selectOption(value);
        const reset = () => page.locator('#reset').click();
        const cells = selector => page.locator(selector).evaluateAll(rows => rows.map(row => [...row.cells].map(cell => cell.textContent)));

        // Alerts: opens on active alerts in remediation priority order.
        await open(complete);
        assert.match(await page.locator('#heading').textContent(), /^Alerts$/);
        assert.equal(await page.locator('nav a').count(), 5);
        assert.equal(await page.locator('#state').inputValue(), 'active');
        assert.deepEqual(await metrics(), ['5','5','1 / 2','0 / 0','7.0']);
        const priorityIds = await page.locator('#alerts td.title > a').allTextContents();
        assert.deepEqual(priorityIds.map(text => text.match(/^#(\d+)/)[1]), ['1','2','7','6','5']);
        await page.locator('#alerts summary').first().click();
        assert.equal(await page.locator('#alerts details').first().getAttribute('open'), '');
        assert.match(await page.locator('#alerts details').first().textContent(), /Upgrade to a compatible fixed version/);
        assert.match(await page.locator('#coverage-summary').textContent(), /3\/3 repositories read completely/);
        assert.match(await page.locator('#coverage-summary').textContent(), /Autofix pull requests read for 1\/1 Autofix-enabled repositories;/);
        assert.equal(await page.locator('#coverage.partial').count(), 0);
        assert.equal(await page.locator('img').count(), 0);
        assert.equal(await page.evaluate(() => typeof globalThis.injected), 'undefined');
        assert.deepEqual(await page.evaluate(() => [
            age('2025-02-31T00:00:00Z'), age('not-a-date'), age('2027-01-01T00:00:00Z'), age(null)
        ]), [null,null,null,null], 'Invalid and future dates must not contribute to age metrics');

        await select('state','');
        assert.equal(await rowCount(), 8);
        assert.deepEqual(await metrics(), ['8','5','1 / 2','1 / 1','7.0']);
        assert.match(await page.locator('#alerts tr').first().textContent(), /#1 Finding 1/);
        await select('project','API');
        assert.equal(await rowCount(), 1);
        assert.deepEqual(await metrics(), ['1','1','0 / 1','0 / 0','5.0']);
        await select('repository','r3');
        assert.equal(await rowCount(), 0);
        await reset();
        assert.equal(await page.locator('#state').inputValue(), 'active', 'Reset restores the active default');
        await select('severity','high');
        assert.equal(await rowCount(), 2);
        assert.equal((await metrics())[4], '5.0');
        await select('type','secret');
        assert.equal(await rowCount(), 1);
        assert.equal((await metrics())[4], 'Unknown');
        await reset();
        await select('state','fixed');
        assert.equal(await rowCount(), 1);
        assert.equal((await metrics())[3], '1 / 0');
        assert.match(await page.locator('#alerts').textContent(), /Not active/);
        await select('state','');
        await page.locator('#search').fill('caf\u00e9');
        assert.equal(await rowCount(), 1);
        assert.match(await page.locator('#alerts').textContent(), /<\/script><img/);
        assert.equal(await page.locator('img').count(), 0);
        await page.locator('#search').fill('');
        await page.locator('[data-sort="ProjectName"]').click();
        assert.equal(await page.locator('#alerts tr td').first().textContent(), 'API');
        await page.locator('[data-sort="ProjectName"]').click();
        assert.equal(await page.locator('#alerts tr td').first().textContent(), 'Web & UI');
        const alertUrl = new URL(await page.locator('#alerts a').first().getAttribute('href'));
        assert.equal(alertUrl.origin, 'https://dev.azure.com');
        assert.match(alertUrl.pathname, /\/TestOrg\/p1\/_git\/r1\/alerts$/);

        // Security overview: GHAS-style panels plus one repository table for risk and enablement.
        const legendItems = selector => page.locator(`${selector} .legend li`).allTextContents();
        await page.locator('nav a[href="security-overview.html"]').click();
        await page.locator('#filter-summary').filter({ hasText: 'matching' }).waitFor();
        assert.equal(await page.locator('nav a[aria-current="page"]').textContent(), 'Security overview');
        assert.equal(await page.locator('#kpis').isVisible(), false);
        assert.equal(await page.locator('#severity').isVisible(), false);
        assert.equal(await page.locator('#findings').isVisible(), false);
        const overviewRows = page.locator('#overview .overview-row');
        assert.equal(await overviewRows.count(), 4);
        assert.match(await overviewRows.nth(0).locator('h2').first().textContent(), /Risk 3 repositories/);
        assert.deepEqual(await overviewRows.nth(0).locator(':scope > div').first().locator('.legend li').allTextContents(), ['Critical1','High1','Medium0','Low0','Unknown0','Clear1']);
        assert.deepEqual(await overviewRows.nth(0).locator(':scope > div').nth(1).locator('.legend li').allTextContents(), ['All enabled1/3']);
        assert.match(await overviewRows.nth(0).textContent(), /Feature enablement unknown for 1 repository\./);
        assert.match(await overviewRows.nth(1).locator('h2').textContent(), /Code scanning 2 active alerts/);
        assert.deepEqual(await legendItems('#overview .overview-row:nth-child(2)'), ['Repositories with alerts2','Code Security enabled1/3','CodeQL default setup1/3']);
        assert.match(await overviewRows.nth(2).locator('h2').textContent(), /Dependency scanning 1 active alerts/);
        assert.deepEqual(await legendItems('#overview .overview-row:nth-child(3)'), ['Critical1','High0','Medium0','Low0','Code Security enabled1/3','Dependency scanning auto-injection1/3']);
        assert.deepEqual(await legendItems('#overview .overview-row:nth-child(4)'), ['Repositories with secrets detected1','Secret Protection enabled2/3','Push protection1/3']);
        assert.match(await page.locator('#overview [role="img"]').first().getAttribute('aria-label'), /Critical 1, High 1/);
        assert.equal(await page.locator('#repo-head th').count(), 16);
        assert.deepEqual(await cells('#repo-rows tr'), [
            ['Web & UI','Portal','Critical','4','1','1','1','0','9','Enabled','Enabled','Enabled','Enabled','Enabled','Enabled','Unknown'],
            ['API','Service','High','1','0','1','0','0','5',...Array(7).fill('Unknown')],
            ['API','Empty repository','Clear','0','0','0','0','0','-','Enabled',...Array(6).fill('Disabled')]
        ]);
        if (process.env.REPORT_SCREENSHOT_DIR) {
            await page.locator('#overview').screenshot({path:path.join(process.env.REPORT_SCREENSHOT_DIR,'security-overview-panel.png')});
        }
        await select('project','API');
        assert.match(await overviewRows.nth(0).locator('h2').first().textContent(), /Risk 2 repositories/);
        assert.deepEqual(await legendItems('#overview .overview-row:nth-child(4)'), ['Repositories with secrets detected0','Secret Protection enabled1/2','Push protection0/2']);
        await select('repository','r3');
        assert.equal(await page.locator('#repo-rows tr').count(), 1);

        // Alert trends.
        await open(complete,'alert-trends.html');
        assert.deepEqual(await metrics(), ['4','1','6.0','6.0','1']);
        const trendRows = await cells('#trend-rows tr');
        assert.equal(trendRows.length, 12);
        assert.deepEqual(trendRows[0], ['2025-02','0','0','0']);
        assert.deepEqual(trendRows[11], ['2026-01','4','1','+3']);
        assert.deepEqual(await page.locator('#ttr-severity td').allTextContents(), ['low','1','6.0','6.0']);
        assert.deepEqual(await page.locator('#ttr-type td').allTextContents(), ['dependency','1','6.0','6.0']);
        assert.equal(await page.locator('#state').isVisible(), false);
        assert.equal(await page.locator('#open-trend-total').textContent(), '5');
        assert.match(await page.locator('#open-trend-note').textContent(), /2 of 5 current open alerts charted\. 3 open alerts have missing, invalid, or future/);
        assert.deepEqual(await legendItems('#open-alert-trend'), ['90+ days0','60 - 89 days0','30 - 59 days0','< 30 days2']);
        assert.equal(await page.locator('#open-trend-chart svg[role="img"]').count(), 1);
        assert.equal(await page.locator('#open-trend-chart .trend-area').count(), 4);
        assert.equal(await page.locator('#open-trend-chart .trend-line').count(), 4);
        const dailyRows = await cells('#open-trend-rows tr');
        assert.equal(dailyRows.length, 30);
        assert.deepEqual(dailyRows[0], ['2025-12-12','0','0','0','0','0']);
        assert.deepEqual(dailyRows.find(row => row[0] === '2026-01-07'), ['2026-01-07','0','0','0','3','3']);
        assert.deepEqual(dailyRows.find(row => row[0] === '2026-01-08'), ['2026-01-08','0','0','0','2','2']);
        assert.deepEqual(dailyRows[29], ['2026-01-10','0','0','0','2','2']);
        await page.locator('#open-alert-trend summary').click();
        assert.equal(await page.locator('#open-trend-rows').isVisible(), true);

        const chartPoints = await page.evaluate(() => {
            const sample = [
                {State:'active', FirstDetectionDate:'2025-10-12T00:00:00Z'},
                {State:'active', FirstDetectionDate:'2025-11-11T00:00:00Z'},
                {State:'active', FirstDetectionDate:'2025-12-11T00:00:00Z'},
                {State:'active', FirstDetectionDate:'2026-01-10T00:00:00Z'},
                {State:'fixed', FirstDetectionDate:'2025-09-01T00:00:00Z', FixedDate:'2025-12-20T00:00:00Z'},
                {State:'fixed', FirstDetectionDate:'2025-12-15T00:00:00Z', FixedDate:'2026-01-05T00:00:00Z'},
                {State:'fixed', FirstDetectionDate:'2026-01-09T00:00:00Z', FixedDate:'2026-01-08T00:00:00Z'},
                {State:'dismissed', FirstDetectionDate:'2025-01-01T00:00:00Z'},
                {State:'new-state', FirstDetectionDate:'2025-01-01T00:00:00Z'},
                {State:'active', FirstDetectionDate:'invalid'},
                {State:'active', FirstDetectionDate:'2027-01-01T00:00:00Z'},
                {State:'active', FirstDetectionDate:''}
            ].map(alert => ({...alert, FirstTime:parseDate(alert.FirstDetectionDate), FixedTime:parseDate(alert.FixedDate)}));
            renderOpenAlertTrend(sample);
            return openAlertTrend(sample);
        });
        assert.deepEqual(chartPoints[0], {date:'2025-12-12', counts:[1,1,1,1], total:4});
        assert.deepEqual(chartPoints.find(point => point.date === '2025-12-20').counts, [0,1,1,2]);
        assert.deepEqual(chartPoints.find(point => point.date === '2026-01-05').counts, [0,1,1,1]);
        assert.deepEqual(chartPoints[29], {date:'2026-01-10', counts:[1,1,1,1], total:4}, 'Alerts must cross the 30, 60, and 90 day boundaries at collection time');
        assert.deepEqual(await legendItems('#open-alert-trend'), ['90+ days1','60 - 89 days1','30 - 59 days1','< 30 days1']);
        assert.deepEqual((await cells('#open-trend-rows tr'))[29], ['2026-01-10','1','1','1','1','4']);
        assert.equal(await page.locator('#open-trend-total').textContent(), '7');
        assert.match(await page.locator('#open-trend-note').textContent(), /4 of 7 current open alerts charted/);
        for (const data of await page.locator('#open-trend-chart path').evaluateAll(paths => paths.map(item => item.getAttribute('d')))) {
            assert.doesNotMatch(data, /NaN|Infinity/, 'Chart coordinates must be finite');
        }
        if (process.env.REPORT_SCREENSHOT_DIR) {
            await page.locator('#open-alert-trend summary').click();
            await page.locator('#open-alert-trend').screenshot({path:path.join(process.env.REPORT_SCREENSHOT_DIR,'open-alert-trend.png')});
        }
        await select('severity','high');
        assert.deepEqual(await metrics(), ['1','0','Unknown','Unknown','0']);
        assert.match(await page.locator('#ttr-severity').textContent(), /No fixed alerts with valid dates/);
        assert.equal(await page.locator('#open-trend-total').textContent(), '2');
        assert.deepEqual((await cells('#open-trend-rows tr'))[29], ['2026-01-10','0','0','0','1','1']);
        await select('project','Web & UI');
        assert.equal(await page.locator('#open-trend-total').textContent(), '1');
        assert.equal(await page.locator('#open-trend-empty').isVisible(), true);

        // Autofix usage: one row per project with Autofix enabled, ordered by usage.
        await open(complete,'autofix-usage.html');
        assert.equal(await page.locator('nav a[aria-current="page"]').textContent(), 'Autofix usage');
        assert.equal(await page.locator('#severity').isVisible(), false);
        assert.equal(await page.locator('#findings').isVisible(), false);
        assert.deepEqual(await metrics(), ['1/3','1','4','1 / 2 / 1']);
        assert.deepEqual(await cells('#autofix-rows > tr:not(.autofix-pulls)'), [['Web & UI','1','1','4','1','2','1','2025-12-20','2026-01-08']]);
        assert.equal(await page.locator('#autofix-note').textContent(), 'Autofix enablement unknown for 1 repository; their pull requests were not searched.');
        // Each project lists its Autofix pull requests, newest first, behind a collapsed disclosure.
        const pullList = page.locator('#autofix-rows > tr.autofix-pulls details');
        const pullRows = () => cells('#autofix-rows .autofix-pulls tbody tr');
        assert.equal(await pullList.count(), 1);
        assert.equal(await pullList.getAttribute('open'), null);
        assert.equal(await pullList.locator('summary').textContent(), 'View 4 Autofix pull requests');
        await pullList.locator('summary').click();
        assert.deepEqual(await pullRows(), [
            ['Portal','!13','completed','2026-01-08'],['Portal','!11','active','2026-01-03'],
            ['Portal','!12','completed','2025-12-20'],['Portal','!14','abandoned','Unknown']
        ]);
        const pullLink = pullList.locator('a').first();
        assert.equal(await pullLink.getAttribute('href'), 'https://dev.azure.com/TestOrg/p1/_git/r1/pullrequest/13');
        assert.equal(await pullLink.getAttribute('target'), '_blank');
        assert.match(await pullLink.getAttribute('rel'), /\bnoopener\b/);
        if (process.env.REPORT_SCREENSHOT_DIR) {
            await page.locator('#autofix-report > section').screenshot({path:path.join(process.env.REPORT_SCREENSHOT_DIR,'autofix-usage-panel.png')});
        }
        await page.evaluate(() => {
            run.AutofixPullRequests.push({ProjectName:'Web & UI', RepositoryName:'<img src=x onerror="globalThis.injected=true">', RepositoryId:'r1',
                PullRequestId:15, Status:'active', CreationDate:'2026-01-09T00:00:00Z'});
            render();
        });
        await pullList.locator('summary').click();
        assert.deepEqual((await pullRows())[0], ['<img src=x onerror="globalThis.injected=true">','!15','active','2026-01-09']);
        assert.equal(await page.locator('img').count(), 0);
        assert.equal(await page.evaluate(() => typeof globalThis.injected), 'undefined');
        await select('project','API');
        assert.deepEqual(await metrics(), ['0/2','0','0','0 / 0 / 0']);
        assert.match(await page.locator('#autofix-rows').textContent(), /No repositories with both Code Security and Copilot Autofix enabled/);
        // An organization or project Autofix setting can be on where Code Security is off; neither the repository nor its pull requests count.
        await page.evaluate(() => {
            run.Repositories.find(repo => repo.Id === 'r3').Enablement.Autofix = true;
            run.AutofixPullRequests.push({ProjectName:'API', RepositoryName:'Empty repository', RepositoryId:'r3', PullRequestId:16, Status:'active', CreationDate:'2026-01-09T00:00:00Z'});
            render();
        });
        assert.deepEqual(await metrics(), ['0/2','0','0','0 / 0 / 0']);
        assert.match(await page.locator('#autofix-rows').textContent(), /No repositories with both Code Security and Copilot Autofix enabled/);
        assert.equal(await page.locator('#autofix-note').textContent(), 'Autofix enablement unknown for 1 repository; their pull requests were not searched.');
        await open(empty,'autofix-usage.html');
        assert.equal((await cells('#autofix-rows tr'))[0][3], '4', 'Autofix usage is independent of alert count');

        await open(partial,'security-overview.html');
        assert.match(await page.locator('#filter-summary').textContent(), /Coverage is incomplete/);
        assert.deepEqual(await overviewRows.first().locator(':scope > div').first().locator('.legend li').allTextContents(),
            ['Critical1','High0','Medium0','Low0','Incomplete2','Unknown0','Clear0']);
        const partialRisks = (await cells('#repo-rows tr')).map(row => [row[2],row[3]]);
        assert.deepEqual(partialRisks, [['Critical','4'],['Incomplete (highest observed: High)','1'],['Incomplete','0']]);
        await open(partial,'autofix-usage.html');
        assert.match(await page.locator('#coverage-summary').textContent(), /Autofix pull requests read for 0\/1 Autofix-enabled repositories;/);
        assert.equal(await page.locator('#autofix-note').textContent(), 'Autofix enablement unknown for 1 repository; their pull requests were not searched.'
            + ' Autofix pull requests could not be fully read for 1 repository; counts may be understated.');
        await open(empty,'security-overview.html');
        assert.deepEqual(await page.locator('#overview .overview-row').first().locator(':scope > div').first().locator('.legend li').allTextContents(), ['Critical0','High0','Medium0','Low0','Unknown1','Clear2']);
        await open(empty,'alert-trends.html');
        assert.deepEqual(await metrics(), ['0','0','Unknown','Unknown','0']);
        assert.equal(await page.locator('#open-trend-total').textContent(), '0');
        assert.equal(await page.locator('#open-trend-empty').isVisible(), true);
        assert.deepEqual((await cells('#open-trend-rows tr'))[29], ['2026-01-10','0','0','0','0','0']);

        await open(volume);
        await select('state','');
        assert.equal(await rowCount(), 50);
        assert.match(await page.locator('#page').textContent(), /Page 1 of 2 \| 58 alerts/);
        await page.locator('#next').click();
        assert.equal(await rowCount(), 8);
        assert.equal(await page.locator('#next').isDisabled(), true);
        await page.locator('#previous').click();
        assert.equal(await rowCount(), 50);

        await open(empty);
        assert.equal(await page.locator('#empty').isVisible(), true);
        assert.equal((await metrics())[4], 'Unknown');
        assert.equal(await page.locator('#coverage.partial').count(), 0);
        await open(closed);
        assert.equal(await page.locator('#state').inputValue(), 'active');
        assert.equal(await rowCount(), 0);
        await select('state','');
        assert.equal(await rowCount(), 2);
        await reset();
        assert.equal(await page.locator('#state').inputValue(), 'active');
        assert.equal(await rowCount(), 0);
        for (const file of pages) {
            await open(partial,file);
            assert.match(await page.locator('#coverage.partial').textContent(), /PARTIAL COLLECTION/);
            assert.match(await page.locator('#coverage-details').textContent(), /INCOMPLETE/);
        }
        await open(partialEmpty);
        assert.match(await page.locator('#empty').textContent(), /not a clean bill of health/);
        await open(partialEmpty,'alert-trends.html');
        assert.match(await page.locator('#open-trend-empty').textContent(), /Coverage is incomplete; this is not a clean bill of health/);

        for (const [label, directory] of [['complete',complete],['partial',partial],['empty',empty]]) {
            for (const file of pages) {
                await open(directory,file);
                await page.setViewportSize({ width: 390, height: 844 });
                assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true, `${label}/${file} must not overflow on mobile`);
                await page.setViewportSize({ width: 1280, height: 720 });
            }
        }
        if (process.env.REPORT_SCREENSHOT_DIR) {
            for (const file of pages) {
                await open(complete,file);
                if (file === 'autofix-usage.html') await page.locator('#autofix-rows .autofix-pulls summary').click();
                await page.screenshot({path:path.join(process.env.REPORT_SCREENSHOT_DIR,file.replace('.html','.png')),fullPage:true});
            }
        }

        // The offline theme switch carries across report links without changing the CSV link or filters.
        await open(partial);
        const themeToggle = page.getByRole('switch', { name: 'Dark mode', exact: true });
        const style = (selector, property) => page.locator(selector).first().evaluate(
            (element, property) => getComputedStyle(element).getPropertyValue(property), property);
        const palette = () => Promise.all(['html', '#coverage', '#project', '#findings th']
            .map(selector => style(selector, 'background-color')));
        const darkPalette = await palette();
        assert.equal(await style('html','color-scheme'), 'dark');
        assert.equal(await themeToggle.getAttribute('aria-checked'), 'true');
        await select('state','');
        await themeToggle.focus();
        await page.keyboard.press('Space');
        assert.equal(await themeToggle.getAttribute('aria-checked'), 'false');
        assert.equal(await style('html','color-scheme'), 'light');
        (await palette()).forEach((color,index) => assert.notEqual(color,darkPalette[index]));
        assert.equal(await page.locator('#state').inputValue(), '');
        assert.equal(await page.locator('nav a', { hasText: 'Download full CSV' }).getAttribute('href'), 'All-ADO-Alerts.csv');
        await page.reload();
        assert.equal(await themeToggle.getAttribute('aria-checked'), 'false');
        for (const file of pages) {
            await page.locator(`nav a[href^="${file}"]`).click();
            assert.equal(await themeToggle.getAttribute('aria-checked'), 'false');
            assert.equal(await style('html','color-scheme'), 'light');
            assert.equal(await page.locator(`nav a[aria-current="page"][href^="${file}"]`).count(), 1);
        }
        await page.locator('nav a', { hasText: 'Alert trends' }).click();
        const lightChartFill = await style('.trend-age-new .trend-area','fill');
        await themeToggle.click();
        assert.equal(await themeToggle.getAttribute('aria-checked'), 'true');
        assert.notEqual(await style('.trend-age-new .trend-area','fill'), lightChartFill);
        await page.emulateMedia({ media: 'print' });
        assert.equal(await style('html','color-scheme'), 'light');
        assert.equal(await themeToggle.isVisible(), false);
        await page.emulateMedia({ media: 'screen' });
        await page.locator('nav a', { hasText: /^Alerts$/ }).click();
        assert.deepEqual(await palette(), darkPalette);

        assert.deepEqual(errors, [], 'No browser script/CSP errors');
        assert.deepEqual(externalRequests, [], 'Reports must not request external resources');
        console.log('Browser checks passed: offline HTML, exact KPIs, filters and defaults, sorting, links, pagination, priority ordering, guidance, security overview, repository table, alert trends, age-grouped area chart and daily data, Autofix usage, hostile text, empty/partial runs, mobile layout, and theme switching.');
        await context.close();
    } finally {
        await browser.close();
    }
})().catch(error => { console.error(error); process.exitCode = 1; });
