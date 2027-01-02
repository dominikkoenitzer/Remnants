/*---------------------------------------------------------------------------------------------
 *  Copyright (c) Microsoft Corporation. All rights reserved.
 *  Licensed under the MIT License. See License.txt in the project root for license information.
 *--------------------------------------------------------------------------------------------*/

import assert from 'assert';
import { Emitter } from '../../../../../base/common/event.js';
import { ensureNoDisposablesAreLeakedInTestSuite } from '../../../../../base/test/common/utils.js';
import { CommandsRegistry } from '../../../../../platform/commands/common/commands.js';
import { ServicesAccessor } from '../../../../../platform/instantiation/common/instantiation.js';
import { Registry } from '../../../../../platform/registry/common/platform.js';
import { Extensions as ViewExtensions, IViewDescriptor, IViewDescriptorService, IViewsRegistry, ViewContainer, ViewContainerLocation } from '../../../../common/views.js';
import { IWorkbenchLayoutService, Parts } from '../../../../services/layout/browser/layoutService.js';
import { IPaneCompositePartService } from '../../../../services/panecomposite/browser/panecomposite.js';
import { IStatusbarEntry, IStatusbarService } from '../../../../services/statusbar/browser/statusbar.js';
import { IViewsService } from '../../../../services/views/common/viewsService.js';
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
	let containers: Map<string, ViewContainer>;
	let viewHolders: Map<string, string>;
	let inactiveViews: Set<string>;
	let hiddenViews: Set<string>;
	let collapsed: Set<string>;
	let onDidChangeContainer: Emitter<void>;
	let onDidChangeActiveViews: Emitter<void>;
	let onDidChangeVisibleViews: Emitter<void>;
	let viewsService: IViewsService;

	const partOf = (location: ViewContainerLocation) => location === ViewContainerLocation.Panel ? Parts.PANEL_PART : location === ViewContainerLocation.AuxiliaryBar ? Parts.AUXILIARYBAR_PART : Parts.SIDEBAR_PART;
	const locationOf = (part: string) => [ViewContainerLocation.Sidebar, ViewContainerLocation.Panel, ViewContainerLocation.AuxiliaryBar].find(location => partOf(location) === part)!;

	const containerFor = (id: string) => {
		const container = containers.get(id) ?? { id } as ViewContainer;
		containers.set(id, container);
		return container;
	};

	const viewsIn = (containerId: string) => [...viewHolders].filter(([, holder]) => holder === containerId).map(([id]) => id);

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
		containers = new Map();
		viewHolders = new Map();
		inactiveViews = new Set();
		hiddenViews = new Set();
		collapsed = new Set();
		onDidChangeContainer = disposables.add(new Emitter<void>());
		onDidChangeActiveViews = disposables.add(new Emitter<void>());
		onDidChangeVisibleViews = disposables.add(new Emitter<void>());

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
			getViewContainerById: containerFor,
			getViewContainerByViewId: (id: string) => viewHolders.has(id) ? containerFor(viewHolders.get(id)!) : null,
			getViewContainerModel: (container: ViewContainer) => ({
				activeViewDescriptors: viewsIn(container.id).filter(id => !inactiveViews.has(id)).map(id => ({ id })),
				visibleViewDescriptors: viewsIn(container.id).filter(id => !inactiveViews.has(id) && !hiddenViews.has(id)).map(id => ({ id })),
				onDidChangeActiveViewDescriptors: onDidChangeActiveViews.event,
				onDidAddVisibleViewDescriptors: onDidChangeVisibleViews.event,
				onDidRemoveVisibleViewDescriptors: onDidChangeVisibleViews.event,
			}),
			onDidChangeContainer: onDidChangeContainer.event,
			getViewContainerLocation: (container: ViewContainer) => locations.get(container.id) ?? ViewContainerLocation.Sidebar,
		} as unknown as IViewDescriptorService;
		// A view shows while its container does and it is not collapsed; closing the only one hides the part, as viewsService.ts does.
		const onDidChangeViewVisibility = disposables.add(new Emitter<void>());
		const holderOf = (id: string) => viewDescriptorService.getViewContainerByViewId(id)!;
		const holderLocation = (id: string) => viewDescriptorService.getViewContainerLocation(holderOf(id))!;
		viewsService = {
			isViewVisible: (id: string) => active.get(holderLocation(id)) === holderOf(id).id && !collapsed.has(id),
			openView: async (id: string) => {
				await paneCompositeService.openPaneComposite(holderOf(id).id, holderLocation(id));
				collapsed.delete(id);
				onDidChangeViewVisibility.fire();
			},
			closeView: (id: string) => {
				if (viewsIn(holderOf(id).id).length === 1) {
					setPartHidden(true, partOf(holderLocation(id)));
				} else {
					collapsed.add(id);
				}
				onDidChangeViewVisibility.fire();
			},
			onDidChangeViewVisibility: onDidChangeViewVisibility.event,
		} as unknown as IViewsService;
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
			[IViewsService, viewsService],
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
		disposables.add(new RemnantsDockContribution(statusbarService, layoutService, paneCompositeService, viewDescriptorService, viewsService));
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

	// Registers views to a container for one test, as their contributions do.
	async function withViews(containerId: string, ids: string[], run: () => Promise<void>): Promise<void> {
		const views = ids.map(id => ({ id }) as IViewDescriptor);
		const registry = Registry.as<IViewsRegistry>(ViewExtensions.ViewsRegistry);
		registry.registerViews(views, containerFor(containerId));
		ids.forEach(id => viewHolders.set(id, containerId));
		try {
			await run();
		} finally {
			registry.deregisterViews(views, containerFor(containerId));
		}
	}

	// A view dragged into the secondary side bar on its own gets a new container there.
	function dragOut(id: string, from: string): string {
		const to = 'workbench.views.service.auxiliarybar.1';
		viewHolders.set(id, to);
		registered.get(ViewContainerLocation.AuxiliaryBar)!.add(to);
		locations.set(to, ViewContainerLocation.AuxiliaryBar);
		if (!viewsIn(from).some(view => !inactiveViews.has(view))) {
			registered.get(ViewContainerLocation.Sidebar)!.delete(from);
		}
		onDidChangeContainer.fire();
		return to;
	}

	test('a view dragged out of its container on its own is switched where it went', () => withViews(SEARCH, ['test.dock.search'], async () => {
		start();
		await click(SEARCH);
		assert.ok(lit('search'));

		const holder = dragOut('test.dock.search', SEARCH);
		assert.ok(!lit('search'), 'the emptied container does not light the switch');

		await click(SEARCH);
		assert.strictEqual(active.get(ViewContainerLocation.AuxiliaryBar), holder);
		assert.ok(lit('search'));
		await click(SEARCH);
		assert.ok(!visibleParts.has(Parts.AUXILIARYBAR_PART));
		assert.ok(!lit('search'));
	}));

	test('a view left behind that is turned off does not keep the switch, and gets it back when turned on', () => withViews(SCM, ['test.dock.changes', 'test.dock.graph'], async () => {
		inactiveViews.add('test.dock.graph');
		start();
		const holder = dragOut('test.dock.changes', SCM);
		await click(SCM);
		assert.strictEqual(active.get(ViewContainerLocation.AuxiliaryBar), holder);
		assert.ok(lit('source-control'));

		inactiveViews.delete('test.dock.graph');
		registered.get(ViewContainerLocation.Sidebar)!.add(SCM);
		onDidChangeActiveViews.fire();
		assert.ok(!lit('source-control'), 'the own container is closed');
		await click(SCM);
		assert.strictEqual(active.get(ViewContainerLocation.Sidebar), SCM);
		assert.ok(lit('source-control'));
	}));

	test('a view left behind that the user has hidden does not keep the switch, and gets it back when shown', () => withViews(SCM, ['test.dock.changes', 'test.dock.graph'], async () => {
		viewHolders.set('test.dock.changes', 'workbench.panel.terminal');
		locations.set('workbench.panel.terminal', ViewContainerLocation.Panel);
		hiddenViews.add('test.dock.graph');
		start();

		await click(SCM);
		assert.strictEqual(active.get(ViewContainerLocation.Panel), 'workbench.panel.terminal');
		assert.strictEqual(active.get(ViewContainerLocation.Sidebar), EXPLORER, 'the empty container stays shut');
		assert.ok(lit('source-control'));

		hiddenViews.delete('test.dock.graph');
		onDidChangeVisibleViews.fire();
		assert.ok(!lit('source-control'), 'the own container is closed');
		await click(SCM);
		assert.strictEqual(active.get(ViewContainerLocation.Sidebar), SCM);
	}));

	test('a view that shares the container of another one is switched alone', () => withViews(SEARCH, ['test.dock.search'], () => withViews(EXPLORER, ['test.dock.files'], async () => {
		viewHolders.set('test.dock.search', EXPLORER);
		registered.get(ViewContainerLocation.Sidebar)!.delete(SEARCH);
		collapsed.add('test.dock.search');
		start();
		assert.ok(lit('files'));
		assert.ok(!lit('search'), 'search is collapsed below the files');

		await click(SEARCH);
		assert.ok(lit('search'));
		assert.ok(lit('files'));
		await click(SEARCH);
		assert.ok(!lit('search'));
		assert.ok(visibleParts.has(Parts.SIDEBAR_PART), 'the side bar stays open for the explorer');
		assert.ok(lit('files'));
	})));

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
