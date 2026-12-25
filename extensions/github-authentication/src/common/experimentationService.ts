/*---------------------------------------------------------------------------------------------
 *  Copyright (c) Microsoft Corporation. All rights reserved.
 *  Licensed under the MIT License. See License.txt in the project root for license information.
 *--------------------------------------------------------------------------------------------*/

import type TelemetryReporter from '@vscode/extension-telemetry';

/** Passes events on to the reporter. No experiment service is asked: it would call out at every sign-in. */
export class ExperimentationTelemetry {

	constructor(private readonly baseReporter: Pick<TelemetryReporter, 'sendTelemetryEvent' | 'sendTelemetryErrorEvent' | 'dispose'>) { }

	async sendTelemetryEvent(eventName: string, properties?: Record<string, string>, measurements?: Record<string, number>): Promise<void> {
		this.baseReporter.sendTelemetryEvent(eventName, properties, measurements);
	}

	async sendTelemetryErrorEvent(eventName: string, properties?: Record<string, string>): Promise<void> {
		this.baseReporter.sendTelemetryErrorEvent(eventName, properties);
	}

	dispose(): Promise<any> {
		return this.baseReporter.dispose();
	}
}
