// The one button: takes the open page as the browser shows it and hands it to
// the Anthorum app on this computer (lib/web_clip_server.dart). Nothing is
// sent anywhere else, and nothing is read before the button is pressed.
const app = 'http://127.0.0.1:29170/page';

// Runs in the page.
function openPage() {
  return {
    url: document.URL,
    title: document.title,
    html: document.documentElement.outerHTML,
  };
}

// The mark on the button, and the words when the mouse rests on it.
async function show(tabId, mark, colour, words) {
  await chrome.action.setBadgeBackgroundColor({ tabId, color: colour });
  await chrome.action.setBadgeText({ tabId, text: mark });
  await chrome.action.setTitle({ tabId, title: words });
}

async function save(tab) {
  const failed = (words) => show(tab.id, '!', '#b3261e', words);
  let page;
  try {
    const [answer] = await chrome.scripting.executeScript({
      target: { tabId: tab.id },
      func: openPage,
    });
    page = answer.result;
  } catch {
    return failed('The browser does not let add-ons read this page');
  }
  await show(tab.id, '…', '#5f6368', 'Saving to Anthorum');
  let response;
  try {
    response = await fetch(app, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(page),
      // An app that hangs would leave the button at "…". A long page with
      // pictures takes a while to save, so not shorter.
      signal: AbortSignal.timeout(60000),
    });
  } catch {
    return failed(
      'Anthorum did not answer. Open it and switch on Settings > Extensions > Save from the web',
    );
  }
  const result = await response.json().catch(() => ({}));
  if (!response.ok) {
    return failed(`Not saved: ${result.error ?? response.status}`);
  }
  return show(
    tab.id,
    '✓',
    '#1e7d34',
    `${result.status === 'exists' ? 'Saved already' : 'Saved'}: ${result.title}`,
  );
}

chrome.action.onClicked.addListener(save);
