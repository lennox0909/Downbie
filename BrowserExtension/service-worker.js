const MENU_DOWNLOAD_PAGE = "downbie-download-page";
const MENU_DOWNLOAD_LINK = "downbie-download-link";
const ALARM_CLEAR_BADGE = "downbie-clear-badge";

chrome.runtime.onInstalled.addListener(() => {
  chrome.contextMenus.removeAll(() => {
    chrome.contextMenus.create({
      id: MENU_DOWNLOAD_PAGE,
      title: "使用 Downbie 下載此頁面",
      contexts: ["page", "video", "audio"]
    });

    chrome.contextMenus.create({
      id: MENU_DOWNLOAD_LINK,
      title: "使用 Downbie 下載此連結",
      contexts: ["link"]
    });
  });
});

async function sendToDownbie(targetUrl, title) {
  if (!targetUrl || (!targetUrl.startsWith("http://") && !targetUrl.startsWith("https://"))) {
    await flashBadge("!", "#D97706");
    return;
  }

  const params = new URLSearchParams({ url: targetUrl });
  if (title && title.trim().length > 0) {
    params.set("title", title.trim());
  }

  const downbieSchemeUrl = `downbie://download?${params.toString()}`;

  try {
    const tempTab = await chrome.tabs.create({ url: downbieSchemeUrl, active: true });
    await flashBadge("✓", "#16A34A");
    if (tempTab && typeof tempTab.id === "number") {
      await chrome.alarms.create(`close-tab-${tempTab.id}`, { delayInMinutes: 0.05 });
    }
  } catch (err) {
    console.error("Failed to launch Downbie URL scheme:", err);
    await flashBadge("!", "#DC2626");
  }
}

async function flashBadge(text, color) {
  await chrome.action.setBadgeBackgroundColor({ color });
  await chrome.action.setBadgeText({ text });
  await chrome.alarms.create(ALARM_CLEAR_BADGE, { delayInMinutes: 0.08 });
}

chrome.action.onClicked.addListener(async (tab) => {
  if (!tab || !tab.url) {
    await flashBadge("!", "#D97706");
    return;
  }
  await sendToDownbie(tab.url, tab.title || "");
});

chrome.contextMenus.onClicked.addListener(async (info, tab) => {
  if (info.menuItemId === MENU_DOWNLOAD_LINK && info.linkUrl) {
    await sendToDownbie(info.linkUrl, tab?.title || "");
  } else if (info.menuItemId === MENU_DOWNLOAD_PAGE) {
    const url = info.srcUrl || info.pageUrl || tab?.url;
    await sendToDownbie(url, tab?.title || "");
  }
});

chrome.alarms.onAlarm.addListener(async (alarm) => {
  if (alarm.name === ALARM_CLEAR_BADGE) {
    await chrome.action.setBadgeText({ text: "" });
    return;
  }
  if (alarm.name.startsWith("close-tab-")) {
    const tabId = Number(alarm.name.replace("close-tab-", ""));
    if (!Number.isNaN(tabId)) {
      try {
        await chrome.tabs.remove(tabId);
      } catch {
        // Tab may already be closed by the user
      }
    }
  }
});
