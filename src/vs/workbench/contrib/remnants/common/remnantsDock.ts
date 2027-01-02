/*---------------------------------------------------------------------------------------------
 *  Copyright (c) Microsoft Corporation. All rights reserved.
 *  Licensed under the MIT License. See License.txt in the project root for license information.
 *--------------------------------------------------------------------------------------------*/

/**
 * The container a switch acts on: its own while it holds any of its views, otherwise the one its first view went to.
 * `holders` names, for each view registered to the container, the container it is in now.
 */
export function dockTarget(containerId: string, holders: readonly (string | undefined)[]): string {
	return holders.includes(containerId) ? containerId : holders.find(holder => holder !== undefined) ?? containerId;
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
