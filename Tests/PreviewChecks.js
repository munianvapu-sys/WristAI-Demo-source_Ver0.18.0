(async () => {
  const results = [];
  function check(condition, label) {
    if (!condition) throw Error(label);
    results.push(label);
  }
  const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
  const originalFetch = window.fetch;
  const localKeys = [CHAT_KEY, ...Object.keys(providers).map(provider => storageKey(SETTINGS_KEY, provider))];
  const sessionKeys = Object.keys(providers).map(provider => storageKey(SESSION_KEY, provider));
  const previousLocal = new Map(localKeys.map(key => [key, localStorage.getItem(key)]));
  const previousSession = new Map(sessionKeys.map(key => [key, sessionStorage.getItem(key)]));
  try {
    check(document.querySelector('.app-title')?.textContent === 'Lunar Client', 'Preview boots');
    check([...document.querySelectorAll('.provider-name')].map(node => node.textContent).join(',') === 'DeepSeek,豆包,ChatGPT', 'Home shows the three model groups');
    setSize(42);
    check(device.clientWidth === 187 && device.clientHeight === 223, '42mm canvas is 187 × 223 points');
    const groupList = document.querySelector('.list');
    check(groupList.scrollHeight <= groupList.clientHeight + 1,
      'All three model groups fit on the 42mm home screen (' + groupList.scrollHeight + '/' + groupList.clientHeight + ')');
    setSize(46);
    check(device.clientWidth === 208 && device.clientHeight === 248, '46mm canvas is 208 × 248 points');
    setSize(42);
    check(endpoint('https://example.test/v1/') === 'https://example.test/v1/chat/completions', 'API base path is preserved');
    check(endpoint('https://example.test/chat/completions') === 'https://example.test/chat/completions', 'Complete endpoint is not duplicated');
    let rejected = false;
    try { endpoint('http://example.test'); } catch { rejected = true; }
    check(rejected, 'Insecure URL is rejected');
    const legacy = {id:'legacy', messages:[{role:'user', text:'旧版历史'}], updatedAt:1};
    persistChats([legacy]);
    const oldHistory = localStorage.getItem(CHAT_KEY);
    for (const provider of Object.keys(providers)) {
      localStorage.setItem(storageKey(SETTINGS_KEY, provider), JSON.stringify({
        baseURL:'https://' + provider + '.example.test/v1', model:'existing-' + provider, demoMode:true
      }));
      sessionStorage.setItem(storageKey(SESSION_KEY, provider), 'upgrade-fixture-' + provider);
      openGroup(provider);
      openSettings();
      check(document.getElementById('modelName').value === 'existing-' + provider &&
        document.getElementById('apiKey').placeholder.includes('留空保留'),
        'Existing connection and saved key appear for ' + provider);
      backPage(); backPage();
    }
    check(localStorage.getItem(CHAT_KEY) === oldHistory && chats[0].updatedAt === 1,
      'Opening the redesigned screens preserves the legacy archive byte for byte');
    for (const provider of Object.keys(providers)) {
      check(settingsFor(provider).model === 'existing-' + provider && keyFor(provider) === 'upgrade-fixture-' + provider,
        'Navigation preserves settings and key for ' + provider);
      localStorage.removeItem(storageKey(SETTINGS_KEY, provider));
      sessionStorage.removeItem(storageKey(SESSION_KEY, provider));
    }
    document.querySelector('[data-provider="deepseek"]').click();
    check(document.querySelector('.conversation-title')?.textContent === '旧版历史', 'Legacy conversations appear in DeepSeek');
    backPage();
    document.querySelector('[data-provider="doubao"]').click();
    check(!document.querySelector('.conversation-row'), 'Other groups do not see legacy history');
    backPage();
    openGroup('deepseek');
    deleteChat(legacy.id);
    newChat();
    const first = view.id;
    document.querySelector('.composer').click();
    check(!document.getElementById('watchSheet').hidden, 'Composer opens inside the watch display');
    document.getElementById('composerInput').value = '还没写完的问题';
    document.getElementById('composerInput').dispatchEvent(new Event('input'));
    closeWatchSheet();
    document.querySelector('.composer').click();
    check(document.getElementById('composerInput').value === '还没写完的问题', 'Dismissing the composer keeps the draft');
    document.getElementById('composerInput').value = '  如何安排今天的学习？  ';
    document.querySelector('#composerForm button[type="submit"]').click();
    check(document.getElementById('watchSheet').hidden && document.querySelector('.new-message.user'), 'Sending closes the sheet and animates the message');
    check(document.querySelector('.composer').textContent.includes('停止生成') && !document.querySelector('.composer').disabled,
      'Stop stays reachable in the fixed bottom action');
    await wait(850);
    check(current().messages.length === 2, 'Demo reply completes');
    check(current().messages[0].text === '如何安排今天的学习？', 'Whitespace is trimmed');
    sendMessage('  ');
    check(current().messages.length === 2, 'Blank message does not add a turn');
    sendMessage('继续');
    document.querySelector('.composer').click();
    check(document.querySelector('.composer.retry') && current().messages.at(-1).role === 'user',
      'Stopping preserves the question and changes the bottom action to retry');
    document.querySelector('.composer.retry').click();
    await wait(850);
    check(current().messages.length === 4 && !activeRequests.has('deepseek'), 'Stop followed by immediate retry produces one answer');
    check(current().messages[3].text.includes('第 2 轮'), 'Conversation context counts independently');
    goList();
    check(document.querySelector('.conversation-preview')?.textContent.includes('第 2 轮'),
      'Conversation cards show the latest message preview');
    check(!document.querySelector('.conversation-preview').textContent.includes('**'),
      'Conversation previews render Markdown as readable text');
    const newBounds = document.querySelector('.new-button').getBoundingClientRect();
    const listBounds = device.getBoundingClientRect();
    check(newBounds.bottom < listBounds.bottom && newBounds.height >= 44 * 1.8 - 1,
      'New conversation remains in the bottom safe area with a 44-point target');
    openChat(first);
    sendMessage('继续等回复');
    goList(); backPage(); openGroup('doubao'); newChat();
    const second = view.id;
    sendMessage('看看排版');
    check(activeRequests.has('deepseek') && activeRequests.has('doubao'), 'Two model groups can generate independently');
    goList();
    await wait(850);
    openChat(second);
    check(current().messages[1].text.includes('科学速览'), 'Independent chat renders the science sample');
    check(document.querySelector('.reply-rich h3')?.textContent === '科学速览' &&
      document.querySelector('.reply-rich msqrt') && document.querySelector('.reply-rich msup') &&
      document.querySelector('.reply-rich mtext')?.textContent === 'H₂O', 'Markdown and structural math render inside the watch display');
    const parsed = new DOMParser().parseFromString(ReplyFormatter.render([
      '## 标题',
      '普通 **粗体** 与 *斜体*；费用 $5 和 $10。',
      '\u0060\u0060\u0060html',
      '<img src="https://example.test/remote.png" onerror="alert(1)">',
      '\u0060\u0060\u0060',
      '| 物理量 | 值 |',
      '| --- | --- |',
      '| 光速 | $3 \\times 10^8$ |',
      '\\[',
      '\\frac{1}{\\sqrt{2}}',
      '\\]',
      '原样保留 \\(\\begin{matrix}a&b\\end{matrix}\\)',
      '[外链](https://example.test) [危险链接](javascript:alert(1))'
    ].join('\n')), 'text/html');
    check(parsed.querySelector('mfrac msqrt') && parsed.querySelector('dl') &&
      parsed.querySelector('strong')?.textContent === '粗体' && parsed.querySelector('em')?.textContent === '斜体',
      'Rich reply includes fractions, roots, table cards and inline Markdown');
    check(!parsed.querySelector('img') && !parsed.querySelector('a[href^="javascript:"]') &&
      parsed.querySelector('code')?.textContent.startsWith('<img') &&
      parsed.body.textContent.includes('费用 $5 和 $10') &&
      parsed.body.textContent.includes('\\begin{matrix}a&b\\end{matrix}'),
      'Code and unsupported math stay literal and model HTML does not execute');
    check(JSON.parse(localStorage.getItem(CHAT_KEY)).length === 2, 'Histories persist in browser storage');
    openSettings(); backPage();
    check(view.page === 'chat' && view.id === second, 'Settings returns to the original chat');
    goList();
    const secondOptions = [...document.querySelectorAll('.row-action')].find(button => button.dataset.chat === second);
    secondOptions.click();
    document.getElementById('renameOption').click();
    document.querySelector('#renameForm input').value = '第二段';
    document.querySelector('#renameForm button[type="submit"]').click();
    check(document.querySelector('.conversation-title').textContent === '第二段', 'Conversation options rename a chat inside the watch display');
    openSettings();
    document.getElementById('baseURL').value = 'https://doubao.example.test/v1';
    document.getElementById('modelName').value = 'doubao-test';
    document.getElementById('apiKey').value = 'fake-doubao-key';
    document.getElementById('demoMode').checked = false;
    saveSettings();
    check(keyFor('doubao') === 'fake-doubao-key' && !keyFor('deepseek'), 'Key is stored only in its group');
    backPage();
    deleteChat(second); openChat(first);
    check(chats.length === 1 && current().messages.length === 6, 'Deleting one conversation preserves the other');

    let captured;
    goList(); openSettings();
    document.getElementById('baseURL').value = 'https://example.test/v1';
    document.getElementById('apiKey').value = 'fake-preview-test-key';
    document.getElementById('demoMode').checked = false;
    saveSettings();
    document.getElementById('baseURL').value = 'https://another.example.test/v1';
    saveSettings();
    check(settingsFor('deepseek').baseURL === 'https://example.test/v1' &&
      keyFor('doubao') === 'fake-doubao-key', 'Changing origins requires a new key and leaves other settings intact');
    backPage(); openChat(first);
    window.fetch = async (url, options) => {
      captured = {url, options, payload:JSON.parse(options.body)};
      return {ok:true,json:async()=>({choices:[{message:{content:'这是一条模拟 HTTP 响应。'}}]})};
    };
    sendMessage('请接着解释');
    await wait(50);
    check(captured.url === 'https://example.test/v1/chat/completions', 'Real-mode request uses configured endpoint');
    check(captured.payload.messages.length === 7 && captured.payload.stream === false, 'Request includes only selected conversation context');
    check(captured.options.headers.Authorization === 'Bearer fake-preview-test-key', 'API key goes in authorization header');
    check(!localStorage.getItem(CHAT_KEY).includes('fake-preview-test-key'), 'API key is absent from saved histories');
    window.fetch = async () => ({ok:false,status:401});
    sendMessage('失败后可以重试吗？');
    await wait(50);
    check(requestErrors.has(first) && current().messages.at(-1).role === 'user', 'HTTP failure preserves question');
    check(document.querySelector('.retry'), 'Failed question offers retry');
    window.fetch = async () => ({ok:true,json:async()=>({choices:[{message:{content:'可以。你也可以随时补充背景。'}}]})});
    retryRequest(); await wait(50);
    check(current().messages.at(-1).role === 'assistant', 'Retry resolves failed question');
    const inputBounds = document.querySelector('.composer').getBoundingClientRect();
    const watchBounds = document.getElementById('device').getBoundingClientRect();
    check(inputBounds.bottom < watchBounds.bottom && document.getElementById('chatScroll').clientHeight > 0,
      'Composer stays visible below the scrolling chat on the smaller canvas');
    return {passed:results.length, checks:results};
  } finally {
    window.fetch = originalFetch;
    for (const request of activeRequests.values()) request.operation.abort();
    activeRequests.clear();
    for (const [key, value] of previousLocal) {
      if (value === null) localStorage.removeItem(key);
      else localStorage.setItem(key, value);
    }
    for (const [key, value] of previousSession) {
      if (value === null) sessionStorage.removeItem(key);
      else sessionStorage.setItem(key, value);
    }
    drafts.clear();
    closeWatchSheet();
    closeToast();
    chats = readJSON(CHAT_KEY, []);
    view = {page:'groups'};
    render();
  }
})().then(result => {
  const report=document.createElement('pre');
  report.id='preview-check-result';
  report.hidden=true;
  report.textContent=JSON.stringify(result);
  document.body.append(report);
  document.body.dataset.checkResult='passed';
}).catch(error => {
  const report=document.createElement('pre');
  report.id='preview-check-result';
  report.hidden=true;
  report.textContent=error.stack||error.message;
  document.body.append(report);
  document.body.dataset.checkResult='failed';
});
