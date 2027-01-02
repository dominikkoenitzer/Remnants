/*---------------------------------------------------------------------------------------------
 *  Copyright (c) Microsoft Corporation. All rights reserved.
 *  Licensed under the MIT License. See License.txt in the project root for license information.
 *--------------------------------------------------------------------------------------------*/

import { Registry } from '../../../../platform/registry/common/platform.js';
import { Extensions as ViewExtensions, IViewDescriptorService, IViewsRegistry, ViewContainer } from '../../../common/views.js';

/**
 * The view a switch acts on once its own container has nothing left to show: the first of its views that is active elsewhere.
 * Undefined while the container itself can be opened.
 */
export function movedView(viewDescriptorService: IViewDescriptorService, containerId: string): string | undefined {
	const isActiveIn = (container: ViewContainer, viewId?: string) => viewDescriptorService.getViewContainerModel(container).activeViewDescriptors.some(view => viewId === undefined || view.id === viewId);
	const own = viewDescriptorService.getViewContainerById(containerId);
	if (!own || isActiveIn(own)) {
		return undefined;
	}
	return Registry.as<IViewsRegistry>(ViewExtensions.ViewsRegistry).getViews(own).find(view => {
		const holder = viewDescriptorService.getViewContainerByViewId(view.id);
		return holder && holder !== own && isActiveIn(holder, view.id);
	})?.id;
}

// The accessible part of the status bar dock switches: the name stays the plain
// label and the state goes into the ARIA state attribute.

export interface IDockSwitchAccessibility {
	readonly ariaLabel: string;
	readonly ariaPressed?: boolean;
	readonly ariaExpanded?: boolean;
	readonly ariaControls?: string;
}

/** A side bar view switch toggles its own view on and off. */
export function dockViewSwitchAccessibility(label: string, showing: boolean): IDockSwitchAccessibility {
	return { ariaLabel: label, ariaPressed: showing };
}

/** The panel switch shows or hides the panel element with the given id. */
export function dockPanelSwitchAccessibility(label: string, showing: boolean, panelId: string): IDockSwitchAccessibility {
	return { ariaLabel: label, ariaExpanded: showing, ariaControls: panelId };
}
