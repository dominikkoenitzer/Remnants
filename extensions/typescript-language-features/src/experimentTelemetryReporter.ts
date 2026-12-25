/*---------------------------------------------------------------------------------------------
 *  Copyright (c) Microsoft Corporation. All rights reserved.
 *  Licensed under the MIT License. See License.txt in the project root for license information.
 *--------------------------------------------------------------------------------------------*/

import VsCodeTelemetryReporter from '@vscode/extension-telemetry';
import * as vscode from 'vscode';

export interface IExperimentationTelemetryReporter extends vscode.Disposable {
	postEventObj(eventName: string, props: { [prop: string]: string }): void;
}

export class ExperimentationTelemetryReporter implements IExperimentationTelemetryReporter {

	private readonly _reporter: VsCodeTelemetryReporter;

	constructor(reporter: VsCodeTelemetryReporter) {
		this._reporter = reporter;
	}

	postEventObj(eventName: string, props: { [prop: string]: string }) {
		this._reporter.sendTelemetryEvent(eventName, props);
	}

	dispose() {
		this._reporter.dispose();
	}
}

