# Ghostdesk Markup for Brave and Chrome

Press **⌃⌘M** on Mac or click **Ghostdesk Markup** in the browser’s Extensions menu.
Drag to circle a headline, draw with **Pen**, or point with **Arrow**. Drag the dotted
handle to move the tools. **Browse** or **Esc** lets you click links while marks stay visible.
Press the shortcut again or click **×** to hide all tools and marks. The shortcut brings
them back on the same page. Reloading or navigating away can clear them.

## Load the optional extension

1. From the Ghostdesk project, run `./extras/browser-markup/build.sh`. It prints a folder path.
2. Open `brave://extensions` or `chrome://extensions`. Turn on **Developer mode** and click **Load unpacked**.
3. Choose the printed folder. On Mac press **⇧⌘G** in the picker to paste the path.
4. Open a regular web page to try it. Browser settings and other protected pages may block drawing.

To change the shortcut or fix a conflict, open `brave://extensions/shortcuts` or
`chrome://extensions/shortcuts`. The suggested shortcut on other platforms is **Ctrl+Shift+Y**.
After changes to Ghostdesk’s tools, run the script again and reload the extension.

The extension runs only when you invoke it on a tab. It uses the same drawing and
target detection code as Ghostdesk, keeps marks in page memory and makes no network
requests. It does not send marks to chats. Use Ghostdesk’s own browser for **Send mark…**.
