// Clicking the extension and pressing its browser shortcut both fire this event.
chrome.action.onClicked.addListener(async tab => {
  const tabId = tab.id
  if (tabId == null) return
  let unavailable = false
  try {
    // The isolated world belongs to this extension and this document. The shared
    // scripts keep the existing board on repeat injections, even after worker sleep.
    const [result] = await chrome.scripting.executeScript({
      target: { tabId },
      world: 'ISOLATED',
      files: ['ink.js']
    })
    unavailable = typeof result?.result !== 'string'
  } catch {
    unavailable = true
  }
  // Protected pages cannot run extensions. Explain this on the icon only.
  const title = unavailable ? 'Drawing unavailable here. Try a regular web page.'
    : chrome.runtime.getManifest().action.default_title
  await Promise.allSettled([
    chrome.action.setTitle({ tabId, title }),
    chrome.action.setBadgeText({ tabId, text: unavailable ? '!' : '' })
  ])
})
