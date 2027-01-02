/*---------------------------------------------------------------------------------------------
 *  Copyright (c) Microsoft Corporation. All rights reserved.
 *  Licensed under the MIT License. See License.txt in the project root for license information.
 *--------------------------------------------------------------------------------------------*/

import assert from 'assert';
import { ensureNoDisposablesAreLeakedInTestSuite } from '../../../../../base/test/common/utils.js';
import { dockPanelSwitchAccessibility, dockTarget, dockViewSwitchAccessibility } from '../../common/remnantsDock.js';

suite('remnantsDock', () => {
	ensureNoDisposablesAreLeakedInTestSuite();

	suite('dockTarget', () => {

		test('a container that keeps one of its views stays the target', () => {
			assert.strictEqual(dockTarget('own', ['other', 'own']), 'own');
		});

		test('an emptied container gives way to the one its first view went to', () => {
			assert.strictEqual(dockTarget('own', [undefined, 'first', 'second']), 'first');
		});

		test('a container without views is its own target', () => {
			assert.strictEqual(dockTarget('own', []), 'own');
		});
	});

	suite('dockViewSwitchAccessibility', () => {

		test('a showing view is pressed', () => {
			assert.deepStrictEqual(dockViewSwitchAccessibility('Sample View', true), { ariaLabel: 'Sample View', ariaPressed: true });
		});

		test('a hidden view is not pressed', () => {
			assert.deepStrictEqual(dockViewSwitchAccessibility('Sample View', false), { ariaLabel: 'Sample View', ariaPressed: false });
		});
	});

	suite('dockPanelSwitchAccessibility', () => {

		test('a showing panel is expanded and names the panel it controls', () => {
			assert.deepStrictEqual(dockPanelSwitchAccessibility('Sample Panel', true, 'sample.panel'), { ariaLabel: 'Sample Panel', ariaExpanded: true, ariaControls: 'sample.panel' });
		});

		test('a hidden panel is collapsed and names the panel it controls', () => {
			assert.deepStrictEqual(dockPanelSwitchAccessibility('Sample Panel', false, 'sample.panel'), { ariaLabel: 'Sample Panel', ariaExpanded: false, ariaControls: 'sample.panel' });
		});
	});
});
