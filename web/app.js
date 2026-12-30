/* global window, document, Element, Uint32Array */
(function () {
  'use strict';

  var STORAGE_KEY = 'lua2048.save.v1';
  var DEFAULT_TIP = '使用方向键 / WASD 移动，也可以在棋盘上滑动。';
  var DIR_KEYS = {
    arrowleft: 'left', a: 'left',
    arrowright: 'right', d: 'right',
    arrowup: 'up', w: 'up',
    arrowdown: 'down', s: 'down'
  };
  var DIR_LABELS = { left: '← 左移', right: '→ 右移', up: '↑ 上移', down: '↓ 下移' };

  var luaApi = null;
  var currentState = null;
  var animating = false;
  var previousScore = null;
  var previousBest = null;
  var overlayMode = null;
  var toastTimer = null;
  var resizeTimer = null;
  var swipeStart = null;
  var els = {};
  var eventsBound = false;

  function $(id) {
    return document.getElementById(id);
  }

  function luaCall(name) {
    var args = Array.prototype.slice.call(arguments, 1);
    var fn = luaApi.get(name);
    return fn.apply(null, args);
  }

  function readStoredSave() {
    try {
      return window.localStorage.getItem(STORAGE_KEY) || '';
    } catch (error) {
      return '';
    }
  }

  function writeStoredSave() {
    if (!luaApi) {
      return false;
    }
    try {
      window.localStorage.setItem(STORAGE_KEY, luaCall('getSave'));
      return true;
    } catch (error) {
      return false;
    }
  }

  function freshSeed() {
    var range = 2147483646;
    try {
      if (window.crypto && window.crypto.getRandomValues) {
        var values = new Uint32Array(1);
        window.crypto.getRandomValues(values);
        return (values[0] % range) + 1;
      }
    } catch (error) {
      // fall through to the time-based seed
    }
    return (Date.now() % range) + 1;
  }

  function showToast(message, duration) {
    if (!els.toast) {
      return;
    }
    els.toast.textContent = message;
    els.toast.classList.add('is-visible');
    window.clearTimeout(toastTimer);
    toastTimer = window.setTimeout(function () {
      els.toast.classList.remove('is-visible');
    }, duration || 1900);
  }

  function setTip(text, isHint) {
    els.hintText.textContent = text;
    els.hintText.classList.toggle('is-hint', Boolean(isHint));
  }

  function clearHintHighlight() {
    var buttons = document.querySelectorAll('.dpad-btn');
    for (var i = 0; i < buttons.length; i += 1) {
      buttons[i].classList.remove('is-hint');
    }
  }

  function showFatal(error) {
    if (window.console && window.console.error) {
      window.console.error(error);
    }
    document.body.classList.add('is-ready');
    if (els.hintText) {
      var message = error && error.message ? error.message : String(error);
      els.hintText.textContent = 'Lua 引擎加载失败：' + message;
      els.hintText.classList.add('is-hint');
    }
    showToast('Lua 引擎加载失败，请刷新页面重试', 4200);
  }

  // ---------------------------------------------------------------------------
  // Geometry and tile rendering
  // ---------------------------------------------------------------------------

  function measureBoard() {
    var width = els.board.clientWidth || 560;
    var gap = Math.max(7, Math.round(width * 0.0225));
    var cell = (width - gap * 5) / 4;
    var radius = Math.max(8, Math.round(cell * 0.115));
    els.board.style.setProperty('--gap', gap + 'px');
    els.board.style.setProperty('--tile-radius', radius + 'px');
    return { width: width, gap: gap, cell: cell, radius: radius };
  }

  function tilePosition(index, metrics) {
    var row = Math.floor(index / 4);
    var col = index % 4;
    return {
      row: row,
      col: col,
      x: metrics.gap + col * (metrics.cell + metrics.gap),
      y: metrics.gap + row * (metrics.cell + metrics.gap)
    };
  }

  function tileFontSize(value, cell) {
    var digits = String(value).length;
    if (digits <= 2) { return cell * 0.43; }
    if (digits === 3) { return cell * 0.37; }
    if (digits === 4) { return cell * 0.31; }
    if (digits === 5) { return cell * 0.26; }
    return cell * 0.22;
  }

  function tileColorClass(value) {
    var known = [2, 4, 8, 16, 32, 64, 128, 256, 512, 1024, 2048];
    return known.indexOf(value) >= 0 ? 'tile-' + value : 'tile-super';
  }

  function makeTileElement(value, index, metrics, extraClass) {
    var pos = tilePosition(index, metrics);
    var node = document.createElement('div');
    node.className = 'tile ' + tileColorClass(value) + (extraClass ? ' ' + extraClass : '');
    node.dataset.value = String(value);
    node.dataset.row = String(pos.row);
    node.dataset.col = String(pos.col);
    node.style.left = pos.x + 'px';
    node.style.top = pos.y + 'px';
    node.style.width = metrics.cell + 'px';
    node.style.height = metrics.cell + 'px';
    node.style.borderRadius = metrics.radius + 'px';
    node.style.fontSize = tileFontSize(value, metrics.cell) + 'px';
    node.textContent = String(value);
    return node;
  }

  function bumpScoreCard(node) {
    if (!node) {
      return;
    }
    node.classList.remove('is-bump');
    void node.offsetWidth;
    node.classList.add('is-bump');
    window.setTimeout(function () {
      node.classList.remove('is-bump');
    }, 360);
  }

  function updateControls(state) {
    var playing = Boolean(state) && state.status === 'playing';
    els.btnUndo.disabled = !state || !state.canUndo || animating;
    els.btnHint.disabled = !playing || animating;
    var buttons = document.querySelectorAll('.dpad-btn');
    for (var i = 0; i < buttons.length; i += 1) {
      buttons[i].disabled = !playing || animating;
    }
    els.board.setAttribute('aria-busy', animating ? 'true' : 'false');
  }

  function hideOverlay() {
    overlayMode = null;
    els.overlay.hidden = true;
    els.overlay.className = 'board-overlay';
  }

  function showOverlay(mode, state) {
    overlayMode = mode;
    els.overlay.className = 'board-overlay ' + (mode === 'win' ? 'is-win' : 'is-over');
    if (mode === 'win') {
      els.overlayKicker.textContent = 'NICE! 2048';
      els.overlayTitle.textContent = '你合出了 2048！';
      els.overlayText.textContent = '继续挑战更高的分数，看看还能走多远。';
      els.overlayPrimary.textContent = '继续挑战';
      els.overlaySecondary.textContent = '重新开始';
      els.overlayPrimary.disabled = false;
    } else {
      els.overlayKicker.textContent = 'GAME OVER';
      els.overlayTitle.textContent = '没有可移动的牌了';
      els.overlayText.textContent = state.score > 0
        ? '本局得分 ' + state.score + '，撤销一步或者重新开始。'
        : '棋盘已满且无法合并，撤销一步或者重新开始。';
      els.overlayPrimary.textContent = '撤销一步';
      els.overlaySecondary.textContent = '重新开始';
      els.overlayPrimary.disabled = !state.canUndo;
    }
    els.overlay.hidden = false;
    // Restart the fade/pop animation when a new overlay appears.
    els.overlay.style.animation = 'none';
    void els.overlay.offsetWidth;
    els.overlay.style.animation = '';
  }

  function syncOverlay(state) {
    if (!state || state.status === 'playing') {
      hideOverlay();
      return;
    }
    showOverlay(state.status === 'won' ? 'win' : 'over', state);
  }

  function render(state, options) {
    var opts = options || {};
    var oldScore = previousScore;
    var oldBest = previousBest;
    currentState = state;

    var metrics = measureBoard();
    while (els.tileLayer.firstChild) {
      els.tileLayer.removeChild(els.tileLayer.firstChild);
    }
    var merged = {};
    (opts.mergedCells || []).forEach(function (cell) { merged[cell] = true; });
    var spawnedIndex = opts.spawned ? opts.spawned.index : -1;
    var fragment = document.createDocumentFragment();
    for (var i = 0; i < 16; i += 1) {
      var value = state.board[i];
      if (!value) {
        continue;
      }
      var extra = '';
      if (merged[i + 1]) { extra += ' tile-merged'; }
      if (spawnedIndex === i + 1) { extra += ' tile-new'; }
      fragment.appendChild(makeTileElement(value, i, metrics, extra.trim()));
    }
    els.tileLayer.appendChild(fragment);

    els.board.dataset.status = state.status;
    els.score.textContent = String(state.score);
    els.best.textContent = String(state.best);
    els.moves.textContent = String(state.moves);
    els.seed.textContent = '#' + state.seed;
    if (oldScore !== null && state.score > oldScore) { bumpScoreCard(els.scoreCard); }
    if (oldBest !== null && state.best > oldBest) { bumpScoreCard(els.bestCard); }
    previousScore = state.score;
    previousBest = state.best;

    syncOverlay(state);
    updateControls(state);
  }

  // ---------------------------------------------------------------------------
  // Actions
  // ---------------------------------------------------------------------------

  function playSlide(transitions, done) {
    var metrics = measureBoard();
    var reduce = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    while (els.motionLayer.firstChild) {
      els.motionLayer.removeChild(els.motionLayer.firstChild);
    }
    var fragment = document.createDocumentFragment();
    transitions.forEach(function (transition) {
      var source = transition.from - 1;
      var dest = transition.to - 1;
      var from = tilePosition(source, metrics);
      var to = tilePosition(dest, metrics);
      var node = makeTileElement(transition.value, dest, metrics, 'motion-tile');
      var dx = from.x - to.x;
      var dy = from.y - to.y;
      if (!reduce && (dx !== 0 || dy !== 0)) {
        node.style.transform = 'translate(' + dx + 'px,' + dy + 'px)';
        // Web Animations API gives a compositor-friendly slide; the timeout below is the
        // single completion signal so older engines still finish cleanly.
        if (typeof Element.prototype.animate === 'function') {
          node.animate(
            [
              { transform: 'translate(' + dx + 'px,' + dy + 'px)' },
              { transform: 'translate(0px, 0px)' }
            ],
            { duration: 118, easing: 'cubic-bezier(0.2, 0.65, 0.3, 1)', fill: 'both' }
          );
        } else {
          node.style.transform = 'translate(0px, 0px)';
        }
      }
      fragment.appendChild(node);
    });
    els.motionLayer.appendChild(fragment);
    window.setTimeout(function () {
      while (els.motionLayer.firstChild) {
        els.motionLayer.removeChild(els.motionLayer.firstChild);
      }
      done();
    }, reduce ? 0 : 135);
  }

  function nudgeBoard() {
    els.board.classList.remove('is-shaking');
    void els.board.offsetWidth;
    els.board.classList.add('is-shaking');
    window.setTimeout(function () {
      els.board.classList.remove('is-shaking');
    }, 250);
  }

  function performMove(direction) {
    if (!luaApi || animating || !currentState) {
      return;
    }
    if (currentState.status !== 'playing') {
      syncOverlay(currentState);
      return;
    }
    var payload;
    try {
      payload = JSON.parse(luaCall('move', direction));
    } catch (error) {
      showFatal(error);
      return;
    }

    if (!payload.moved) {
      clearHintHighlight();
      setTip('这个方向没有可移动的牌，换个方向试试。', false);
      nudgeBoard();
      return;
    }

    clearHintHighlight();
    setTip(DEFAULT_TIP, false);
    var before = currentState;
    var after = payload.state;

    function finish() {
      animating = false;
      els.board.classList.remove('is-animating');
      while (els.motionLayer.firstChild) {
        els.motionLayer.removeChild(els.motionLayer.firstChild);
      }
      previousScore = before.score;
      previousBest = before.best;
      render(after, { mergedCells: payload.mergedCells, spawned: payload.spawned });
      writeStoredSave();
    }

    var canAnimate = typeof Element.prototype.animate === 'function'
      && !(window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches);
    if (canAnimate && payload.transitions && payload.transitions.length > 0) {
      animating = true;
      els.board.classList.add('is-animating');
      updateControls(currentState);
      playSlide(payload.transitions, finish);
    } else {
      finish();
    }
  }

  function undoAction() {
    if (!luaApi || animating) {
      return;
    }
    var response;
    try {
      response = JSON.parse(luaCall('undo'));
    } catch (error) {
      showFatal(error);
      return;
    }
    if (!response.undone) {
      showToast('没有可以撤销的步骤', 1400);
      return;
    }
    hideOverlay();
    clearHintHighlight();
    previousScore = response.state.score;
    previousBest = response.state.best;
    setTip('已撤销上一步，可以换一个方向再试试。', false);
    render(response.state);
    writeStoredSave();
    showToast('已撤销上一步', 1400);
  }

  function continueAction() {
    if (!luaApi || animating) {
      return;
    }
    var response;
    try {
      response = JSON.parse(luaCall('continueAfterWin'));
    } catch (error) {
      showFatal(error);
      return;
    }
    if (!response.continued) {
      return;
    }
    hideOverlay();
    clearHintHighlight();
    previousScore = response.state.score;
    previousBest = response.state.best;
    setTip('继续挑战！之后再合出 2048 不会打断你。', true);
    render(response.state);
    writeStoredSave();
    if (response.state.status === 'over') {
      showToast('没有可走的步了，可以撤销或重新开始', 1900);
    }
  }

  function newGameAction() {
    if (!luaApi || animating) {
      return;
    }
    var state;
    try {
      state = JSON.parse(luaCall('newGame', freshSeed()));
    } catch (error) {
      showFatal(error);
      return;
    }
    hideOverlay();
    clearHintHighlight();
    previousScore = null;
    previousBest = null;
    setTip(DEFAULT_TIP, false);
    render(state);
    writeStoredSave();
    showToast('新局已开始 · 种子 #' + state.seed, 1700);
  }

  function hintAction() {
    if (!luaApi || animating || !currentState || currentState.status !== 'playing') {
      return;
    }
    var response;
    try {
      response = JSON.parse(luaCall('hint'));
    } catch (error) {
      showFatal(error);
      return;
    }
    clearHintHighlight();
    if (!response.direction) {
      setTip('当前没有可推荐的方向。', false);
      return;
    }
    var button = document.querySelector('.dpad-btn[data-dir="' + response.direction + '"]');
    if (button) {
      button.classList.add('is-hint');
    }
    setTip('推荐 ' + DIR_LABELS[response.direction] + '：按单步评估，这一步更利于保留空格和连续牌序。', true);
  }

  // ---------------------------------------------------------------------------
  // Events and boot
  // ---------------------------------------------------------------------------

  function bindEvents() {
    if (eventsBound) {
      return;
    }
    eventsBound = true;

    els.btnHint.addEventListener('click', hintAction);
    els.btnUndo.addEventListener('click', undoAction);
    els.btnNew.addEventListener('click', newGameAction);

    var dirButtons = document.querySelectorAll('.dpad-btn');
    for (var i = 0; i < dirButtons.length; i += 1) {
      dirButtons[i].addEventListener('click', function (event) {
        performMove(event.currentTarget.dataset.dir);
      });
    }

    els.overlayPrimary.addEventListener('click', function () {
      if (overlayMode === 'win') {
        continueAction();
      } else if (overlayMode === 'over') {
        undoAction();
      }
    });
    els.overlaySecondary.addEventListener('click', newGameAction);

    document.addEventListener('keydown', function (event) {
      var key = String(event.key || '').toLowerCase();
      if ((event.ctrlKey || event.metaKey) && key === 'z') {
        event.preventDefault();
        undoAction();
        return;
      }
      if (event.altKey || event.ctrlKey || event.metaKey) {
        return;
      }
      if (Object.prototype.hasOwnProperty.call(DIR_KEYS, key)) {
        event.preventDefault();
        performMove(DIR_KEYS[key]);
      } else if (key === 'u') {
        event.preventDefault();
        undoAction();
      } else if (key === 'h') {
        event.preventDefault();
        hintAction();
      } else if (key === 'n') {
        event.preventDefault();
        newGameAction();
      }
    });

    els.board.addEventListener('pointerdown', function (event) {
      if (event.button !== undefined && event.button !== 0) {
        return;
      }
      if (currentState && currentState.status !== 'playing') {
        return;
      }
      swipeStart = { x: event.clientX, y: event.clientY, id: event.pointerId };
    });
    window.addEventListener('pointerup', function (event) {
      if (!swipeStart || event.pointerId !== swipeStart.id) {
        return;
      }
      var dx = event.clientX - swipeStart.x;
      var dy = event.clientY - swipeStart.y;
      swipeStart = null;
      if (Math.max(Math.abs(dx), Math.abs(dy)) < 22) {
        return;
      }
      if (Math.abs(dx) > Math.abs(dy)) {
        performMove(dx > 0 ? 'right' : 'left');
      } else {
        performMove(dy > 0 ? 'down' : 'up');
      }
    });
    window.addEventListener('pointercancel', function () {
      swipeStart = null;
    });

    window.addEventListener('resize', function () {
      window.clearTimeout(resizeTimer);
      resizeTimer = window.setTimeout(function () {
        if (currentState && !animating) {
          render(currentState);
        }
      }, 90);
    });
  }

  function cacheElements() {
    els = {
      board: $('board'),
      tileLayer: $('tile-layer'),
      motionLayer: $('motion-layer'),
      score: $('score'),
      best: $('best'),
      moves: $('moves'),
      seed: $('seed'),
      scoreCard: $('score-card'),
      bestCard: $('best-card'),
      btnHint: $('btn-hint'),
      btnUndo: $('btn-undo'),
      btnNew: $('btn-new'),
      hintText: $('hint-text'),
      overlay: $('overlay'),
      overlayKicker: $('overlay-kicker'),
      overlayTitle: $('overlay-title'),
      overlayText: $('overlay-text'),
      overlayPrimary: $('overlay-primary'),
      overlaySecondary: $('overlay-secondary'),
      toast: $('toast')
    };
  }

  function attach(api) {
    luaApi = api;
    cacheElements();
    bindEvents();

    var stored = '';
    var result;
    try {
      stored = readStoredSave();
      result = JSON.parse(luaCall('init', stored, freshSeed()));
    } catch (error) {
      showFatal(error);
      return;
    }

    previousScore = null;
    previousBest = null;
    hideOverlay();
    setTip(DEFAULT_TIP, false);
    render(result.state);
    if (!result.loaded) {
      writeStoredSave();
    }
    window.setTimeout(function () {
      document.body.classList.add('is-ready');
    }, 30);
    if (result.loaded) {
      showToast('已恢复上次进度', 1500);
    } else if (stored) {
      showToast('存档无效，已开始新局', 2100);
    }
  }

  window.Lua2048Host = {
    api: null,
    attach: function (api) {
      this.api = api;
      attach(api);
    },
    getState: function () {
      return currentState;
    },
    getSaveText: function () {
      return luaApi ? luaCall('getSave') : '';
    },
    isAnimating: function () {
      return animating;
    }
  };
}());
