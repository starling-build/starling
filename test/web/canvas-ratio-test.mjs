// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The canvas's pixel ratio (web/host/starling.js canvasRatio): a phone draws at 2x at most. It was written once with
// `screen.width` inside startStarling, where `screen` is the bitmap renderer's context (no width), so the cap never
// applied and a 3x iPhone drew a 1179x2319 canvas.
import { test } from 'node:test';
import assert from 'node:assert/strict';

// starling.js registers page-level listeners as it loads; the stubs let node import it for its pure functions.
globalThis.window ??= { addEventListener() {}, matchMedia: () => ({ matches: false }) };
globalThis.document ??= { addEventListener() {} };
const { canvasRatio, keyboardCanvasHeight } = await import('../../web/host/starling.js');

test('a 3x phone draws at 2x', () => {
  assert.equal(canvasRatio({ dpr: 3, coarse: true, screenWidth: 393, screenHeight: 852 }), 2);
  assert.equal(canvasRatio({ dpr: 3, coarse: true, screenWidth: 852, screenHeight: 393 }), 2, 'turned sideways');
});

test('a 2x or 1x phone keeps its own ratio', () => {
  assert.equal(canvasRatio({ dpr: 2, coarse: true, screenWidth: 375, screenHeight: 667 }), 2);
  assert.equal(canvasRatio({ dpr: 1, coarse: true, screenWidth: 360, screenHeight: 640 }), 1);
});

test('a tablet and a desktop keep the screen ratio', () => {
  assert.equal(canvasRatio({ dpr: 2, coarse: true, screenWidth: 820, screenHeight: 1180 }), 2);
  assert.equal(canvasRatio({ dpr: 3, coarse: false, screenWidth: 400, screenHeight: 700 }), 3, 'a mouse on a narrow window is not a phone');
  assert.equal(canvasRatio({ dpr: 3, coarse: true, screenWidth: 1000, screenHeight: 700 }), 3);
});

test('a missing ratio is 1', () => {
  assert.equal(canvasRatio({ dpr: undefined, coarse: false, screenWidth: 1000, screenHeight: 700 }), 1);
});

test('a keyboard shrinks the canvas to the visible height, and a text reader or a full view does not', () => {
  assert.equal(keyboardCanvasHeight({ readingText: false, visualHeight: 400, innerHeight: 714, scale: 1 }), 400);
  assert.equal(keyboardCanvasHeight({ readingText: true, visualHeight: 400, innerHeight: 714, scale: 1 }), null);
  assert.equal(keyboardCanvasHeight({ readingText: false, visualHeight: 714, innerHeight: 714, scale: 1 }), null);
});

test('a pinch-zoomed page is not a keyboard: the canvas keeps its height (R-WEB-8)', () => {
  // Zoomed 2x, the visual viewport is half the window: the canvas must not become half its size, reflowing the post.
  assert.equal(keyboardCanvasHeight({ readingText: false, visualHeight: 357, innerHeight: 714, scale: 2 }), null);
  assert.equal(keyboardCanvasHeight({ readingText: false, visualHeight: 600, innerHeight: 714, scale: 1.19 }), null);
});
