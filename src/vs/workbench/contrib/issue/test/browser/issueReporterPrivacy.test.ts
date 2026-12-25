/*---------------------------------------------------------------------------------------------
 *  Copyright (c) Microsoft Corporation. All rights reserved.
 *  Licensed under the MIT License. See License.txt in the project root for license information.
 *--------------------------------------------------------------------------------------------*/

import assert from 'assert';
import { SinonStub, stub } from 'sinon';
import { safeSetInnerHtml } from '../../../../../base/browser/domSanitize.js';
import { mainWindow } from '../../../../../base/browser/window.js';
import { timeout } from '../../../../../base/common/async.js';
import { Event } from '../../../../../base/common/event.js';
import { IProductConfiguration } from '../../../../../base/common/product.js';
import { mock } from '../../../../../base/test/common/mock.js';
import { ensureNoDisposablesAreLeakedInTestSuite } from '../../../../../base/test/common/utils.js';
import { IContextMenuService, IContextViewService } from '../../../../../platform/contextview/browser/contextView.js';
import { IFileDialogService } from '../../../../../platform/dialogs/common/dialogs.js';
import { IFileService } from '../../../../../platform/files/common/files.js';
import { IOpenerService } from '../../../../../platform/opener/common/opener.js';
import product from '../../../../../platform/product/common/product.js';
import { TestThemeService } from '../../../../../platform/theme/test/common/testThemeService.js';
import { IAuthenticationService } from '../../../../services/authentication/common/authentication.js';
import { BaseIssueReporterService } from '../../browser/baseIssueReporterService.js';
import { IssueReporterOverlay } from '../../browser/issueReporterOverlay.js';
import BaseHtml from '../../browser/issueReporterPage.js';
import { IIssueFormService, IssueReporterData, IssueReporterExtensionData, IssueSource, IssueType } from '../../common/issue.js';

// Longer than the pause after which the forms used to search on their own.
const SEARCH_PAUSE = 400;

const extension: IssueReporterExtensionData = {
	id: 'example.tools',
	name: 'tools',
	displayName: 'Example Tools',
	publisher: 'example',
	version: '1.0.0',
	isTheme: false,
	isBuiltin: false,
	repositoryUrl: 'https://github.com/example/tools',
	bugsUrl: undefined,
	extensionData: undefined,
	extensionTemplate: undefined,
};

function aReport(data: Partial<IssueReporterData> = {}): IssueReporterData {
	return {
		styles: {},
		zoomLevel: 0,
		enabledExtensions: [{ ...extension }],
		restrictedMode: false,
		isInstallationPure: true,
		isSessionsWindow: false,
		githubAccessToken: '',
		...data,
	};
}

suite('IssueReporterPrivacyTests', () => {

	const store = ensureNoDisposablesAreLeakedInTestSuite();
	let fetchStub: SinonStub;

	setup(() => {
		fetchStub = stub(globalThis, 'fetch').callsFake(async () => new Response(JSON.stringify({
			items: [{ html_url: 'https://github.com/example/tools/issues/1', title: 'Known issue', state: 'open' }]
		})));
	});

	teardown(() => fetchStub.restore());

	const requests = () => fetchStub.getCalls().map(call => String(call.args[0]));

	suite('classic form', () => {

		function createForm(productPart: Partial<IProductConfiguration> = {}) {
			const page = document.createElement('div');
			safeSetInnerHtml(page, BaseHtml(), {
				allowedTags: { augment: ['input', 'select', 'checkbox', 'textarea'] },
				allowedAttributes: { augment: ['id', 'class', 'style', 'textarea'] }
			});
			const formDocument = document.implementation.createHTMLDocument('');
			formDocument.body.appendChild(page);

			const opened: string[] = [];
			const form = store.add(new BaseIssueReporterService(
				false,
				aReport(),
				{ type: 'Linux', arch: 'x64', release: '1' },
				{ nameShort: 'Remnants', version: '1.0.0', reportIssueUrl: 'https://github.com/example/remnants/issues/new', ...productPart } as IProductConfiguration,
				{ document: formDocument } as unknown as Window,
				false,
				new class extends mock<IIssueFormService>() {
					override async sendReporterMenu() { return undefined; }
				},
				new TestThemeService(),
				new class extends mock<IFileService>() { },
				new class extends mock<IFileDialogService>() { },
				new class extends mock<IContextMenuService>() { },
				new class extends mock<IAuthenticationService>() {
					override readonly onDidChangeSessions = Event.None;
				},
				new class extends mock<IOpenerService>() {
					override async open(target: unknown) { opened.push(String(target)); return true; }
				},
			));
			form.setEventHandlers();

			const set = (id: string, value: string, event: 'input' | 'change') => {
				const element = form.getElementById<HTMLInputElement>(id)!;
				element.value = value;
				element.dispatchEvent(new mainWindow.Event(event));
			};
			const searchButton = () => formDocument.querySelector<HTMLElement>('#similar-issues .search-similar-issues');
			const similarText = () => form.getElementById('similar-issues')!.textContent!.trim();
			return { form, set, searchButton, similarText, opened };
		}

		test('typing a title and a description sends no request', async () => {
			for (const source of ['vscode', 'unknown']) {
				const { set, searchButton, similarText } = createForm();
				set('issue-source', source, 'change');
				set('issue-title', 'made-up title', 'input');
				set('description', 'made-up description', 'input');
				await timeout(SEARCH_PAUSE);
				assert.deepStrictEqual({ source, requests: requests(), button: !!searchButton(), text: similarText() }, { source, requests: [], button: false, text: '' });
			}
		});

		test('choosing an extension sends no request when a title is there', async () => {
			const { set, searchButton } = createForm();
			set('issue-source', 'extension', 'change');
			set('issue-title', 'made-up title', 'input');
			set('extension-selector', extension.id, 'change');
			await timeout(SEARCH_PAUSE);
			assert.deepStrictEqual({ requests: requests(), button: !!searchButton() }, { requests: [], button: true });
		});

		test('the button sends one request with the title alone', async () => {
			const { set, searchButton, similarText } = createForm();
			set('issue-source', 'extension', 'change');
			set('extension-selector', extension.id, 'change');
			await timeout(0);
			set('issue-title', 'made-up title', 'input');
			set('description', 'made-up description', 'input');
			searchButton()!.click();
			await timeout(SEARCH_PAUSE);
			assert.deepStrictEqual(requests(), ['https://api.github.com/search/issues?q=is:issue+repo:example/tools+made-up%20title']);
			assert.strictEqual(fetchStub.firstCall.args[1], undefined);
			assert.ok(similarText().includes('Known issue'));
		});

		test('the marketplace waits for the button when its address is on GitHub', async () => {
			const { set, searchButton } = createForm({ reportMarketplaceIssueUrl: 'https://github.com/example/market/issues/new' });
			set('issue-source', 'marketplace', 'change');
			set('issue-title', 'made-up title', 'input');
			await timeout(SEARCH_PAUSE);
			assert.deepStrictEqual(requests(), []);
			searchButton()!.click();
			await timeout(0);
			assert.deepStrictEqual(requests(), ['https://api.github.com/search/issues?q=is:issue+repo:example/market+made-up%20title']);
		});

		test('an answer that comes after the title changed is not shown', async () => {
			let answer!: (response: Response) => void;
			fetchStub.callsFake(() => new Promise<Response>(resolve => answer = resolve));
			const { set, searchButton, similarText } = createForm();
			set('issue-source', 'extension', 'change');
			set('extension-selector', extension.id, 'change');
			await timeout(0);
			set('issue-title', 'made-up title', 'input');
			searchButton()!.click();
			set('issue-title', 'another title', 'input');
			answer(new Response(JSON.stringify({ items: [{ html_url: 'https://github.com/example/tools/issues/1', title: 'Known issue' }] })));
			await timeout(SEARCH_PAUSE);
			assert.ok(!similarText().includes('Known issue'));
		});

		test('a refused search says so', async () => {
			fetchStub.callsFake(async () => new Response('{"message":"made-up limit"}', { status: 403 }));
			const { set, searchButton, similarText } = createForm();
			set('issue-source', 'extension', 'change');
			set('extension-selector', extension.id, 'change');
			await timeout(0);
			set('issue-title', 'made-up title', 'input');
			searchButton()!.click();
			await timeout(SEARCH_PAUSE);
			assert.strictEqual(similarText(), 'Unable to search for similar issues.');
		});

		test('submitting opens the report page and sends nothing else', async () => {
			const { form, set, opened } = createForm();
			set('issue-source', 'vscode', 'change');
			set('issue-title', 'made-up title', 'input');
			set('description', 'a made-up description that is long enough', 'input');
			assert.strictEqual(await form.createIssue(false), true);
			assert.deepStrictEqual({ requests: requests(), opened: opened.length }, { requests: [], opened: 1 });
			const address = new URL(opened[0]);
			assert.strictEqual(address.origin + address.pathname, 'https://github.com/example/remnants/issues/new');
			assert.strictEqual(address.searchParams.get('title'), 'made-up title');
		});
	});

	suite('new form', () => {

		class TestContextViewService extends mock<IContextViewService>() {
			private readonly element = document.createElement('div');
			override showContextView() { return { close: () => { } }; }
			override hideContextView() { }
			override getContextViewElement() { return this.element; }
			override layout() { }
		}

		function openReview(data: Partial<IssueReporterData>) {
			const container = document.createElement('div');
			const overlay = store.add(new IssueReporterOverlay(aReport({
				issueType: IssueType.Bug,
				issueTitle: 'made-up title',
				issueBody: 'made-up description',
				...data
			}), false, container, new TestContextViewService()));
			overlay.show();
			const find = (selector: string) => container.querySelector<HTMLElement>(selector);
			const next = find('.wizard-next')!;
			next.click();
			next.click();
			return { find, next, overlay };
		}

		test('the review step sends no request and shows nothing about similar issues', async () => {
			for (const issueSource of [IssueSource.VSCode]) {
				const { find } = openReview({ issueSource });
				await timeout(SEARCH_PAUSE);
				const section = find('.wizard-review-similar-section')!;
				assert.deepStrictEqual({ issueSource, requests: requests(), hidden: section.classList.contains('hidden'), text: section.textContent }, { issueSource, requests: [], hidden: true, text: '' });
			}
		});

		test('the button sends one request with the title alone', async () => {
			const { find } = openReview({ issueSource: IssueSource.Extension, extensionId: extension.id });
			await timeout(SEARCH_PAUSE);
			assert.deepStrictEqual(requests(), []);
			find('.wizard-similar-search')!.click();
			await timeout(SEARCH_PAUSE);
			assert.deepStrictEqual(requests(), ['https://api.github.com/search/issues?q=' + encodeURIComponent('is:issue repo:example/tools made-up title')]);
			assert.strictEqual(fetchStub.firstCall.args[1], undefined);
			assert.strictEqual(find('.wizard-similar-link')!.textContent, 'Known issue');
		});

		test('the marketplace waits for the button when its address is on GitHub', async () => {
			const changed = product as { reportMarketplaceIssueUrl?: string };
			const before = changed.reportMarketplaceIssueUrl;
			changed.reportMarketplaceIssueUrl = 'https://github.com/example/market/issues/new';
			try {
				const { find } = openReview({ issueSource: IssueSource.Marketplace });
				await timeout(SEARCH_PAUSE);
				assert.deepStrictEqual(requests(), []);
				find('.wizard-similar-search')!.click();
				await timeout(0);
				assert.strictEqual(requests().length, 1);
			} finally {
				changed.reportMarketplaceIssueUrl = before;
			}
		});

		test('submitting hands the report over and sends no request', async () => {
			const { next, overlay } = openReview({ issueSource: IssueSource.VSCode });
			let title: string | undefined;
			store.add(overlay.onDidSubmit(e => title = e.title));
			next.click();
			await timeout(SEARCH_PAUSE);
			assert.deepStrictEqual({ title, requests: requests() }, { title: 'made-up title', requests: [] });
		});
	});
});
