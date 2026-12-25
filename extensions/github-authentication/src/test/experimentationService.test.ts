/*---------------------------------------------------------------------------------------------
 *  Copyright (c) Microsoft Corporation. All rights reserved.
 *  Licensed under the MIT License. See License.txt in the project root for license information.
 *--------------------------------------------------------------------------------------------*/
import * as assert from 'assert';
import { ExperimentationTelemetry } from '../common/experimentationService';

suite('Sign-in telemetry', () => {
	test('an event goes to the reporter and nowhere else', async () => {
		const original = globalThis.fetch;
		const requests: string[] = [];
		globalThis.fetch = async input => {
			requests.push(String(input));
			throw new Error('no network in this test');
		};
		try {
			const events: unknown[] = [];
			const telemetry = new ExperimentationTelemetry({
				sendTelemetryEvent: (...args: unknown[]) => { events.push(args); },
				sendTelemetryErrorEvent: (...args: unknown[]) => { events.push(args); },
				dispose: async () => { },
			});
			await telemetry.sendTelemetryEvent('session', { isEdu: 'none' });
			await telemetry.sendTelemetryErrorEvent('loginFailed', { reason: 'made up' });
			assert.deepStrictEqual(events, [['session', { isEdu: 'none' }, undefined], ['loginFailed', { reason: 'made up' }]]);
			assert.deepStrictEqual(requests, []);
		} finally {
			globalThis.fetch = original;
		}
	});
});
