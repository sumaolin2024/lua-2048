#!/usr/bin/env node
// Optional end-to-end browser smoke test. It uses the built dist/2048.html file directly
// through file://, drives it with a real headless Chrome/Edge, checks the Lua <-> JS bridge,
// persistence, overlays and responsive layout, and renders the README screenshots.
//
// Requirements: `npm install puppeteer-core` somewhere Node can resolve it, plus Chrome or Edge.
// Run: node tests/browser_smoke.js
'use strict';

const fs = require('fs');
const path = require('path');
const { pathToFileURL } = require('url');

let puppeteer;
try {
    puppeteer = require('puppeteer-core');
} catch (error) {
    console.error('puppeteer-core is not installed. Run `npm install puppeteer-core` in this folder (or set NODE_PATH) and try again.');
    process.exit(2);
}

const root = path.resolve(__dirname, '..');
const distFile = path.join(root, 'dist', '2048.html');
const screenshots = path.join(root, 'screenshots');
if (!fs.existsSync(distFile)) {
    console.error('dist/2048.html is missing. Run `node scripts/build_web.js` first.');
    process.exit(2);
}
fs.mkdirSync(screenshots, { recursive: true });

function findBrowser() {
    const candidates = [
        process.env.CHROME_PATH,
        'C:/Program Files/Google/Chrome/Application/chrome.exe',
        'C:/Program Files (x86)/Google/Chrome/Application/chrome.exe',
        'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
        'C:/Program Files/Microsoft/Edge/Application/msedge.exe',
        '/usr/bin/google-chrome',
        '/usr/bin/chromium',
        '/usr/bin/chromium-browser',
        '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    ].filter(Boolean);
    for (const candidate of candidates) {
        if (fs.existsSync(candidate)) {
            return candidate;
        }
    }
    throw new Error('No Chrome or Edge executable found. Set CHROME_PATH.');
}

const URL = pathToFileURL(distFile).href;
const KEY = 'lua2048.save.v1';
const KEYMAP = { left: 'ArrowLeft', right: 'ArrowRight', up: 'ArrowUp', down: 'ArrowDown' };
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

let passed = 0;
let failed = 0;

function check(condition, name) {
    if (condition) {
        passed += 1;
        console.log('[PASS] ' + name);
    } else {
        failed += 1;
        console.log('[FAIL] ' + name);
    }
    return Boolean(condition);
}

function buildFixtures() {
    return {
        start: {
            version: 1, size: 4, target: 2048, seed: 20261230, rng: 20261230, best: 0,
            board: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 2],
            score: 0, moves: 0, status: 'playing', wonAcknowledged: false, history: [],
        },
        merge: {
            version: 1, size: 4, target: 2048, seed: 424242, rng: 5551212, best: 0,
            board: [2, 2, 0, 0, 4, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
            score: 0, moves: 0, status: 'playing', wonAcknowledged: false, history: [],
        },
        rich: {
            version: 1, size: 4, target: 2048, seed: 20261230, rng: 7654321, best: 5388,
            board: [2, 4, 8, 16, 32, 64, 128, 256, 0, 1024, 512, 32, 4, 8, 16, 64],
            score: 4964, moves: 196, status: 'playing', wonAcknowledged: false,
            history: [{
                board: [2, 4, 8, 16, 32, 64, 128, 256, 0, 1024, 512, 32, 4, 8, 16, 0],
                score: 4960, rng: 7654320, moves: 195, status: 'playing', wonAcknowledged: false,
            }],
        },
        win: {
            version: 1, size: 4, target: 2048, seed: 424243, rng: 1234567, best: 2048,
            board: [2048, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024, 2, 4, 8, 16, 0],
            score: 2048, moves: 50, status: 'won', wonAcknowledged: false,
            history: [{
                board: [1024, 1024, 0, 0, 2, 4, 8, 16, 0, 0, 0, 0, 0, 0, 0, 0],
                score: 0, rng: 1234567, moves: 49, status: 'playing', wonAcknowledged: false,
            }],
        },
        over: {
            version: 1, size: 4, target: 2048, seed: 777001, rng: 777002, best: 512,
            board: [2, 4, 8, 16, 32, 64, 128, 256, 512, 1024, 2, 4, 8, 16, 32, 64],
            score: 512, moves: 80, status: 'over', wonAcknowledged: false,
            history: [{
                board: [2, 4, 8, 16, 32, 64, 128, 256, 512, 1024, 2, 4, 8, 16, 32, 0],
                score: 508, rng: 777003, moves: 79, status: 'playing', wonAcknowledged: false,
            }],
        },
    };
}

(async () => {
    const fixtures = buildFixtures();
    const browser = await puppeteer.launch({
        executablePath: findBrowser(),
        headless: true,
        args: ['--no-sandbox', '--allow-file-access-from-files'],
    });
    const page = await browser.newPage();
    const consoleErrors = [];
    page.on('pageerror', (error) => consoleErrors.push('pageerror: ' + error.message));
    page.on('console', (message) => {
        if (message.type() === 'error') {
            consoleErrors.push('console.error: ' + message.text());
        }
    });

    const waitReady = async () => {
        await page.waitForFunction(() => document.body.classList.contains('is-ready')
            && window.Lua2048Host && window.Lua2048Host.getState());
        await sleep(280);
    };
    const dismissToast = async () => {
        await page.evaluate(() => document.querySelector('#toast').classList.remove('is-visible'));
        await sleep(240);
    };
    const loadSave = async (save) => {
        await page.evaluate((storageKey, value) => {
            if (value === null) {
                window.localStorage.removeItem(storageKey);
            } else {
                window.localStorage.setItem(storageKey, value);
            }
        }, KEY, save === null ? null : (typeof save === 'string' ? save : JSON.stringify(save)));
        await page.reload({ waitUntil: 'load' });
        await waitReady();
    };
    const getState = () => page.evaluate(() => window.Lua2048Host.getState());
    const getHint = () => page.evaluate(() => JSON.parse(window.Lua2048Host.api.get('hint').apply(null, [])));
    const getSave = () => page.evaluate(() => JSON.parse(window.Lua2048Host.api.get('getSave').apply(null, [])));
    const readStored = () => page.evaluate((storageKey) => localStorage.getItem(storageKey), KEY);
    const dom = () => page.evaluate(() => ({
        overlayHidden: document.querySelector('#overlay').hidden,
        overlayClass: document.querySelector('#overlay').className,
        overlayTitle: document.querySelector('#overlay-title').textContent,
        primary: document.querySelector('#overlay-primary').textContent,
        primaryDisabled: document.querySelector('#overlay-primary').disabled,
        undoDisabled: document.querySelector('#btn-undo').disabled,
        hintDisabled: document.querySelector('#btn-hint').disabled,
        dpadDisabled: Array.from(document.querySelectorAll('.dpad-btn')).every((button) => button.disabled),
        hintButtons: Array.from(document.querySelectorAll('.dpad-btn.is-hint')).map((button) => button.dataset.dir),
        tip: document.querySelector('#hint-text').textContent,
        toast: document.querySelector('#toast').textContent,
        toastVisible: document.querySelector('#toast').classList.contains('is-visible'),
        score: document.querySelector('#score').textContent,
        best: document.querySelector('#best').textContent,
        moves: document.querySelector('#moves').textContent,
        seed: document.querySelector('#seed').textContent,
        tileCount: document.querySelectorAll('.tile-layer .tile').length,
        mergedTiles: document.querySelectorAll('.tile-layer .tile-merged').length,
        newTiles: document.querySelectorAll('.tile-layer .tile-new').length,
    }));
    const pressDirection = async (direction, waitMs) => {
        await page.keyboard.press(KEYMAP[direction]);
        await sleep(waitMs === undefined ? 230 : waitMs);
    };
    const boardEquals = (a, b) => JSON.stringify(a) === JSON.stringify(b);

    await page.setViewport({ width: 1440, height: 1000, deviceScaleFactor: 1.5 });
    await page.goto(URL, { waitUntil: 'load' });

    // -------------------------------------------------------------------------
    // Functional checks
    // -------------------------------------------------------------------------
    console.log('== Browser functional checks ==');

    await loadSave(null);
    {
        const state = await getState();
        const info = await dom();
        check(state.moves === 0 && state.score === 0 && state.status === 'playing', 'clean load starts a fresh game');
        check(state.board.filter((value) => value !== 0).length === 2 && info.tileCount === 2, 'a new game renders the two starting tiles');
        check(info.score === '0' && info.best === '0' && info.moves === '0' && info.seed === '#' + state.seed, 'HUD mirrors the Lua state');
        check(info.undoDisabled && !info.hintDisabled && !info.dpadDisabled, 'controls have the right initial enabled state');
        check((await page.title()).includes('2048'), 'page title is set');
        check(consoleErrors.length === 0, 'no browser errors during boot');

        const initial = state;
        const chosen = await getHint();
        check(Boolean(chosen.direction), 'Lua hint returns a direction from a fresh board');
        await page.keyboard.press(KEYMAP[chosen.direction]);
        await sleep(45);
        check(await page.evaluate(() => window.Lua2048Host.isAnimating()), 'a real move runs the 118 ms slide animation');
        await sleep(230);
        const moved = await getState();
        const movedDom = await dom();
        check(moved.moves === 1 && moved.canUndo, 'keyboard move increments moves and enables undo in Lua');
        check(movedDom.moves === '1' && movedDom.tileCount === moved.board.filter((value) => value !== 0).length, 'renderer reflects the new board and moves');
        const storedAfterMove = JSON.parse(await readStored());
        check(storedAfterMove.moves === 1 && storedAfterMove.board.filter((value) => value !== 0).length === movedDom.tileCount, 'localStorage is updated after a move');

        await page.keyboard.press('u');
        await sleep(150);
        const undone = await getState();
        check(undone.moves === 0 && boardEquals(undone.board, initial.board) && !undone.canUndo, 'U key undoes the move and restores the board');

        const again = await getHint();
        await pressDirection(again.direction);
        await page.keyboard.down('Control');
        await page.keyboard.press('z');
        await page.keyboard.up('Control');
        await sleep(150);
        check((await getState()).moves === 0, 'Ctrl+Z undoes the move');
    }

    {
        await loadSave(null);
        const hint = await getHint();
        await page.keyboard.press('h');
        await sleep(110);
        const info = await dom();
        check(info.hintButtons.length === 1 && info.hintButtons[0] === hint.direction, 'H highlights exactly the dpad button suggested by Lua');
        check(info.tip.includes('推荐'), 'hint text explains the recommendation');
        await page.click('.dpad-btn[data-dir="' + hint.direction + '"]');
        await sleep(250);
        const afterDpad = await dom();
        check((await getState()).moves === 1 && afterDpad.hintButtons.length === 0, 'clicking the highlighted dpad button plays the move and clears the hint');
        const stored = JSON.parse(await readStored());
        check(stored.moves === 1, 'dpad move is persisted');
    }

    {
        await loadSave(null);
        const swipe = await getHint();
        const box = await page.$eval('#board', (node) => {
            const rect = node.getBoundingClientRect();
            return { x: rect.x, y: rect.y, width: rect.width, height: rect.height };
        });
        const cx = box.x + box.width * 0.5;
        const cy = box.y + box.height * 0.5;
        const dx = swipe.direction === 'left' ? -90 : (swipe.direction === 'right' ? 90 : 0);
        const dy = swipe.direction === 'up' ? -90 : (swipe.direction === 'down' ? 90 : 0);
        await page.mouse.move(cx, cy);
        await page.mouse.down();
        await page.mouse.move(cx + dx * 0.5, cy + dy * 0.5, { steps: 4 });
        await page.mouse.move(cx + dx, cy + dy, { steps: 4 });
        await page.mouse.up();
        await sleep(260);
        check((await getState()).moves === 1, 'dragging a swipe across the board plays the matching move');
    }

    {
        await loadSave(fixtures.merge);
        const before = await getState();
        await page.keyboard.press('ArrowUp');
        await sleep(100);
        const afterNoop = await getState();
        const noopDom = await dom();
        check(afterNoop.moves === 0 && boardEquals(afterNoop.board, before.board), 'a no-op direction leaves the Lua state untouched');
        check(noopDom.tip.includes('没有可移动'), 'a no-op direction explains itself in the tip area');

        await page.keyboard.press('ArrowLeft');
        await sleep(250);
        const merged = await getState();
        const mergedDom = await dom();
        check(merged.board[0] === 4 && merged.board[4] === 4 && merged.board[5] === 8, 'left move merges 2+2 and shifts row two using Lua rules');
        check(merged.score === 4 && merged.best === 4 && merged.moves === 1, 'merge scores 4 and updates best/moves');
        check(merged.board.filter((value) => value !== 0).length === 4, 'one spawn appears after the merge');
        check(mergedDom.score === '4' && mergedDom.best === '4' && mergedDom.tileCount === 4, 'DOM shows merged score and four tiles');
        check(mergedDom.mergedTiles === 1 && mergedDom.newTiles === 1, 'merged and newly spawned cells get their pop classes');

        const beforeReload = await getState();
        await page.reload({ waitUntil: 'load' });
        await waitReady();
        const afterReload = await getState();
        const reloadDom = await dom();
        check(boardEquals(beforeReload.board, afterReload.board) && afterReload.moves === 1 && afterReload.score === 4 && afterReload.canUndo, 'reloading restores the exact board, score and undo history');
        check(reloadDom.toast.includes('已恢复上次进度'), 'reload shows the restore toast');
    }

    {
        await loadSave(fixtures.merge);
        await page.keyboard.press('ArrowLeft');
        await sleep(240);
        const beforeNew = await getState();
        await page.click('#btn-new');
        await sleep(180);
        const afterNew = await getState();
        const newDom = await dom();
        check(afterNew.moves === 0 && afterNew.score === 0 && !afterNew.canUndo, 'New game resets board, score, moves and history');
        check(afterNew.best === beforeNew.best && afterNew.best === 4, 'New game keeps the best score');
        check(afterNew.seed !== beforeNew.seed, 'New game generates a fresh seed');
        check(newDom.undoDisabled && newDom.overlayHidden, 'controls reflect the fresh game');
        check(newDom.toast.includes('新局已开始'), 'new game shows a toast with the new seed');
        const stored = JSON.parse(await readStored());
        check(stored.seed === afterNew.seed && stored.moves === 0, 'new game is written to localStorage');
    }

    {
        await loadSave(fixtures.win);
        const info = await dom();
        check(!info.overlayHidden && info.overlayClass.includes('is-win') && info.overlayTitle === '你合出了 2048！', 'won state shows the victory overlay');
        check(info.primary === '继续挑战' && !info.primaryDisabled, 'victory overlay offers Continue');
        check(info.dpadDisabled && info.hintDisabled && !info.undoDisabled, 'board controls are disabled while the victory prompt is open');
        await page.click('#overlay-primary');
        await sleep(180);
        const afterContinue = await getState();
        const domAfter = await dom();
        check(afterContinue.status === 'playing' && domAfter.overlayHidden, 'Continue closes the win overlay and resumes play');
        check(!domAfter.dpadDisabled && !domAfter.hintDisabled, 'board controls re-enable after continuing');
        const saved = JSON.parse(await readStored());
        check(saved.status === 'playing' && saved.wonAcknowledged === true, 'continuing sets wonAcknowledged in the saved Lua state');
    }

    {
        await loadSave(fixtures.over);
        const info = await dom();
        check(!info.overlayHidden && info.overlayClass.includes('is-over') && info.overlayTitle === '没有可移动的牌了', 'game-over state shows the over overlay');
        check(info.primary === '撤销一步' && !info.primaryDisabled, 'game-over overlay offers undo because history exists');
        await page.click('#overlay-primary');
        await sleep(200);
        const afterUndo = await getState();
        const domAfter = await dom();
        check(afterUndo.status === 'playing' && afterUndo.moves === 79 && afterUndo.score === 508 && domAfter.overlayHidden, 'undo from game over restores the previous playable state');
        check(domAfter.undoDisabled && !domAfter.dpadDisabled, 'after undoing the only snapshot, undo disables while movement re-enables');
    }

    {
        await loadSave('definitely-not-json');
        const state = await getState();
        const info = await dom();
        check(state.moves === 0 && state.status === 'playing' && state.board.filter((value) => value !== 0).length === 2, 'corrupt localStorage falls back to a fresh game');
        check(info.toast.includes('存档无效'), 'corrupt save fallback is announced to the player');
        const stored = JSON.parse(await readStored());
        check(stored.version === 1 && stored.board.length === 16, 'corrupt save is overwritten by a valid fresh save');
    }

    {
        await page.setViewport({ width: 1366, height: 768, deviceScaleFactor: 1 });
        await loadSave(fixtures.rich);
        const layout = await page.evaluate(() => {
            const app = document.querySelector('#app').getBoundingClientRect();
            const board = document.querySelector('#board').getBoundingClientRect();
            const footer = document.querySelector('.foot').getBoundingClientRect();
            return {
                innerWidth: window.innerWidth, innerHeight: window.innerHeight,
                scrollWidth: document.documentElement.scrollWidth, scrollHeight: document.documentElement.scrollHeight,
                appWidth: app.width, boardWidth: board.width, footerBottom: footer.bottom,
            };
        });
        check(layout.scrollWidth === layout.innerWidth && layout.scrollHeight <= layout.innerHeight, '1366x768 laptop viewport fits without scrolling');
        check(layout.boardWidth > 430 && layout.footerBottom <= layout.innerHeight, 'board remains large and footer stays visible at 1366x768');
    }

    {
        await page.setViewport({ width: 390, height: 844, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
        await loadSave(fixtures.rich);
        const layout = await page.evaluate(() => {
            const board = document.querySelector('#board').getBoundingClientRect();
            const actions = document.querySelector('.actions').getBoundingClientRect();
            const footer = document.querySelector('.foot').getBoundingClientRect();
            return {
                innerWidth: window.innerWidth, innerHeight: window.innerHeight,
                scrollWidth: document.documentElement.scrollWidth, scrollHeight: document.documentElement.scrollHeight,
                boardWidth: board.width, actionsRight: actions.right, footerBottom: footer.bottom,
            };
        });
        check(layout.scrollWidth === layout.innerWidth && layout.scrollHeight <= layout.innerHeight, '390x844 mobile viewport fits without horizontal or vertical scrolling');
        check(layout.boardWidth >= 350 && layout.actionsRight <= layout.innerWidth && layout.footerBottom <= layout.innerHeight, 'mobile board, actions and footer stay inside the viewport');
        const hint = await getHint();
        check(Boolean(hint.direction), 'hint still works on the mobile layout');
        await page.tap('.dpad-btn[data-dir="' + hint.direction + '"]');
        await sleep(300);
        check((await getState()).moves === 197, 'tapping a dpad button moves on a touch viewport');
        await page.setViewport({ width: 1440, height: 1000, deviceScaleFactor: 1.5, isMobile: false, hasTouch: false });
    }

    check(consoleErrors.length === 0, 'no browser errors during all interactions' + (consoleErrors.length ? ': ' + consoleErrors.join(' | ') : ''));

    // -------------------------------------------------------------------------
    // Screenshot rendering (same HTML, clean toast-free states)
    // -------------------------------------------------------------------------
    console.log('\n== Rendering README screenshots ==');

    const prepareShot = async (save) => {
        await page.setViewport({ width: 1440, height: 1000, deviceScaleFactor: 1.5, isMobile: false, hasTouch: false });
        await loadSave(save);
        await sleep(1350);
        await dismissToast();
        await sleep(120);
    };
    const shot = async (name) => {
        await page.screenshot({ path: path.join(screenshots, name) });
        console.log('  wrote screenshots/' + name);
    };

    await prepareShot(fixtures.start);
    await shot('01-start.png');

    await prepareShot(fixtures.rich);
    await shot('02-gameplay.png');
    await page.keyboard.press('h');
    await sleep(300);
    await shot('03-hint.png');

    await prepareShot(fixtures.win);
    await shot('04-win.png');

    await prepareShot(fixtures.over);
    await shot('05-game-over.png');

    await page.setViewport({ width: 390, height: 844, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
    await loadSave(fixtures.rich);
    await sleep(1350);
    await dismissToast();
    await sleep(120);
    await shot('06-mobile.png');

    await browser.close();

    console.log('\n' + passed + ' / ' + (passed + failed) + ' browser checks passed; ' + failed + ' failed.');
    process.exit(failed === 0 ? 0 : 1);
})().catch((error) => {
    console.error(error);
    process.exit(1);
});
