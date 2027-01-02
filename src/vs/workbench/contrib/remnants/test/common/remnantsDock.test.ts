/*---------------------------------------------------------------------------------------------
 *  Copyright (c) Microsoft Corporation. All rights reserved.
 *  Licensed under the MIT License. See License.txt in the project root for license information.
 *--------------------------------------------------------------------------------------------*/

import assert from 'assert';
import { ensureNoDisposablesAreLeakedInTestSuite } from '../../../../../base/test/common/utils.js';
import { Registry } from '../../../../../platform/registry/common/platform.js';
import { Extensions as ViewExtensions, IViewDescriptor, IViewDescriptorService, IViewsRegistry, ViewContainer } from '../../../../common/views.js';
import { dockPanelSwitchAccessibility, dockViewSwitchAccessibility, movedView } from '../../common/remnantsDock.js';

suite('remnantsDock', () => {
	ensureNoDisposablesAreLeakedInTestSuite();

	suite('movedView', () => {

		const own = { id: 'test.movedView.own' } as ViewContainer;
		const other = { id: 'test.movedView.other' } as ViewContainer;
		const views = ['first', 'second'].map(name => ({ id: `test.movedView.${name}` }) as IViewDescriptor);
		const registry = Registry.as<IViewsRegistry>(ViewExtensions.ViewsRegistry);

		setup(() => registry.registerViews(views, own));
		teardown(() => registry.deregisterViews(views, own));

		function moved(holders: ViewContainer[], active: boolean[], hidden: boolean[] = []): string | undefined {
			const activeIn = (container: ViewContainer) => views.filter((_, index) => holders[index] === container && active[index]);
			return movedView({
				getViewContainerById: (id: string) => id === own.id ? own : null,
				getViewContainerByViewId: (id: string) => holders[views.findIndex(view => view.id === id)],
				getViewContainerModel: (container: ViewContainer) => ({ activeViewDescriptors: activeIn(container), visibleViewDescriptors: activeIn(container).filter(view => !hidden[views.indexOf(view)]) }),
			} as unknown as IViewDescriptorService, own.id);
		}

		test('a container that can show one of its views is switched itself', () => {
			assert.strictEqual(moved([other, own], [true, true]), undefined);
		});

		test('a view left behind that is turned off does not keep the switch', () => {
			assert.strictEqual(moved([other, own], [true, false]), views[0].id);
		});

		test('a view left behind that the user has hidden does not keep the switch', () => {
			assert.strictEqual(moved([other, own], [true, true], [false, true]), views[0].id);
		});

		test('a moved view that the user has hidden where it went is still the one to open', () => {
			assert.strictEqual(moved([other, other], [true, false], [true, false]), views[0].id);
		});

		test('a moved view that is turned off is passed over', () => {
			assert.strictEqual(moved([other, other], [false, true]), views[1].id);
		});

		test('nothing is moved when the container only has nothing to show', () => {
			assert.strictEqual(moved([own, own], [false, false]), undefined);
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
