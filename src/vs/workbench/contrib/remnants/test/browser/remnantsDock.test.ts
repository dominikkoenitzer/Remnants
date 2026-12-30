/*---------------------------------------------------------------------------------------------
 *  Copyright (c) Microsoft Corporation. All rights reserved.
 *  Licensed under the MIT License. See License.txt in the project root for license information.
 *--------------------------------------------------------------------------------------------*/

import assert from 'assert';
import { Emitter } from '../../../../../base/common/event.js';
import { ensureNoDisposablesAreLeakedInTestSuite } from '../../../../../base/test/common/utils.js';
import { CommandsRegistry } from '../../../../../platform/commands/common/commands.js';
import { ServicesAccessor } from '../../../../../platform/instantiation/common/instantiation.js';
import { IViewDescriptorService, ViewContainer, ViewContainerLocation } from '../../../../common/views.js';
import { IWorkbenchLayoutService, Parts } from '../../../../services/layout/browser/layoutService.js';
import { IPaneCompositePartService } from '../../../../services/panecomposite/browser/panecomposite.js';
import { IStatusbarEntry, IStatusbarService } from '../../../../services/statusbar/browser/statusbar.js';
import { RemnantsDockContribution } from '../../browser/remnantsDock.contribution.js';

const EXPLORER = 'workbench.view.explorer';
const SEARCH = 'workbench.view.search';
const SCM = 'workbench.view.scm';

suite('RemnantsDock', () => {
	const disposables = ensureNoDisposablesAreLeakedInTestSuite();

	let visibleParts: Set<string>;
	let registered: Map<ViewContainerLocation, Set<string>>;
	let active: Map<ViewContainerLocation, string | undefined>;
	let locations: Map<string, ViewContainerLocation>;
	let entries: Map<string, IStatusbarEntry>;
	let layoutService: IWorkbenchLayoutService;
	let paneCompositeService: IPaneCompositePartService;
	let viewDescriptorService: IViewDescriptorService;
	let statusbarService: IStatusbarService;
	let accessor: ServicesAccessor;

	const partOf = (location: ViewContainerLocation) => location === ViewContainerLocation.Panel ? Parts.PANEL_PART : location === ViewContainerLocation.AuxiliaryBar ? Parts.AUXILIARYBAR_PART : Parts.SIDEBAR_PART;
	const locationOf = (part: string) => [ViewContainerLocation.Sidebar, ViewContainerLocation.Panel, ViewContainerLocation.AuxiliaryBar].find(location => partOf(location) === part)!;

	setup(() => {
		visibleParts = new Set([Parts.SIDEBAR_PART]);
		registered = new Map([
			[ViewContainerLocation.Sidebar, new Set([EXPLORER, SEARCH, SCM, 'workbench.view.debug', 'workbench.view.extensions'])],
			[ViewContainerLocation.Panel, new Set(['workbench.panel.terminal'])],
			[ViewContainerLocation.AuxiliaryBar, new Set<string>()],
		]);
		active = new Map([[ViewContainerLocation.Sidebar, EXPLORER], [ViewContainerLocation.Panel, undefined], [ViewContainerLocation.AuxiliaryBar, undefined]]);
		locations = new Map();
		entries = new Map();

		const onDidChangePartVisibility = disposables.add(new Emitter<void>());
		const onDidPaneCompositeOpen = disposables.add(new Emitter<void>());
		const onDidPaneCompositeClose = disposables.add(new Emitter<void>());

		// Hiding a part closes its pane composite, as the layout does.
		const setPartHidden = (hidden: boolean, part: string) => {
			if (hidden) {
				visibleParts.delete(part);
				active.set(locationOf(part), undefined);
				onDidPaneCompositeClose.fire();
			} else {
				visibleParts.add(part);
			}
			onDidChangePartVisibility.fire();
		};
		layoutService = {
			isVisible: (part: string) => visibleParts.has(part),
			setPartHidden,
			onDidChangePartVisibility: onDidChangePartVisibility.event,
		} as unknown as IWorkbenchLayoutService;
		// Opening a pane composite that is not registered in that part returns undefined, as paneCompositePart.ts does.
		paneCompositeService = {
			getPartId: partOf,
			getActivePaneComposite: (location: ViewContainerLocation) => {
				const id = active.get(location);
				return id ? { getId: () => id } : undefined;
			},
			openPaneComposite: async (id: string, location: ViewContainerLocation) => {
				if (!registered.get(location)!.has(id)) {
					return undefined;
				}
				if (!visibleParts.has(partOf(location))) {
					setPartHidden(false, partOf(location));
				}
				active.set(location, id);
				onDidPaneCompositeOpen.fire();
				return { getId: () => id };
			},
			onDidPaneCompositeOpen: onDidPaneCompositeOpen.event,
			onDidPaneCompositeClose: onDidPaneCompositeClose.event,
		} as unknown as IPaneCompositePartService;
		viewDescriptorService = {
			getViewContainerById: (id: string) => ({ id }) as ViewContainer,
			getViewContainerLocation: (container: ViewContainer) => locations.get(container.id) ?? ViewContainerLocation.Sidebar,
		} as unknown as IViewDescriptorService;
		statusbarService = {
			addEntry: (entry: IStatusbarEntry, id: string) => {
				entries.set(id, entry);
				return { update: (next: IStatusbarEntry) => entries.set(id, next), dispose: () => entries.delete(id) };
			}
		} as unknown as IStatusbarService;
		const services = new Map<unknown, unknown>([
			[IWorkbenchLayoutService, layoutService],
			[IPaneCompositePartService, paneCompositeService],
			[IViewDescriptorService, viewDescriptorService],
		]);
		accessor = { get: (id: unknown) => services.get(id) } as unknown as ServicesAccessor;
	});

	// The view moves as viewsService.ts does it: out of one part's registry, into the other's.
	function move(id: string, to: ViewContainerLocation): void {
		const from = locations.get(id) ?? ViewContainerLocation.Sidebar;
		registered.get(from)!.delete(id);
		if (active.get(from) === id) {
			active.set(from, undefined);
		}
		registered.get(to)!.add(id);
		locations.set(id, to);
	}

	function start(): void {
		disposables.add(new RemnantsDockContribution(statusbarService, layoutService, paneCompositeService, viewDescriptorService));
	}

	function click(id: string): Promise<unknown> {
		return Promise.resolve(CommandsRegistry.getCommand('remnants.dock.toggleSideBarView')!.handler(accessor, id));
	}

	function lit(icon: string): boolean {
		return entries.get(`remnants.dock.${icon}`)?.backgroundColor !== undefined;
	}

	test('a switch opens its view in the side bar and a second click hides the side bar', async () => {
		start();
		await click(SEARCH);
		assert.strictEqual(active.get(ViewContainerLocation.Sidebar), SEARCH);
		assert.ok(lit('search'));
		assert.ok(!lit('files'));
		await click(SEARCH);
		assert.ok(!visibleParts.has(Parts.SIDEBAR_PART));
		assert.ok(!lit('search'));
	});

	for (const [where, location, part] of [
		['panel', ViewContainerLocation.Panel, Parts.PANEL_PART],
		['secondary side bar', ViewContainerLocation.AuxiliaryBar, Parts.AUXILIARYBAR_PART],
	] as const) {
		test(`the Search switch opens, lights and hides Search after it moved to the ${where}`, async () => {
			move(SEARCH, location);
			start();
			await click(SEARCH);
			assert.strictEqual(active.get(location), SEARCH);
			assert.ok(visibleParts.has(part));
			assert.ok(lit('search'));
			assert.ok(lit('files'), 'the side bar still shows the explorer');
			await click(SEARCH);
			assert.ok(!visibleParts.has(part));
			assert.ok(!lit('search'));
			assert.ok(visibleParts.has(Parts.SIDEBAR_PART), 'the side bar is left alone');
		});
	}

	test('two moved views take turns in the secondary side bar', async () => {
		move(SEARCH, ViewContainerLocation.AuxiliaryBar);
		move(SCM, ViewContainerLocation.AuxiliaryBar);
		start();
		await click(SEARCH);
		await click(SCM);
		assert.strictEqual(active.get(ViewContainerLocation.AuxiliaryBar), SCM);
		assert.ok(lit('source-control'));
		assert.ok(!lit('search'));
	});

	test('a view moved away and back opens in the side bar again', async () => {
		move(SEARCH, ViewContainerLocation.Panel);
		move(SEARCH, ViewContainerLocation.Sidebar);
		start();
		await click(SEARCH);
		assert.strictEqual(active.get(ViewContainerLocation.Sidebar), SEARCH);
		assert.ok(lit('search'));
	});
});
