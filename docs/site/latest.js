// Points the download links at the newest release. The links in the page itself are the fallback.
// Asks for the list, because GitHub's "latest" address leaves out pre-releases.
fetch('https://api.github.com/repos/qSharpy/just-print/releases?per_page=10')
  .then((r) => (r.ok ? r.json() : []))
  .then((releases) => {
    const file = (r, pattern) => r.assets.find((a) => pattern.test(a.name));
    const link = (name, asset) =>
      document.querySelectorAll(`[data-${name}]`).forEach((a) => (a.href = asset.browser_download_url));
    const text = (name, value) => document.querySelectorAll(`[data-${name}]`).forEach((e) => (e.textContent = value));

    const apk = /^JustPrint-[\d.]+\.apk$/;
    const ipa = /\.ipa$/;
    // A new release has no files until its build is done, so skip to the first that has them.
    const android = releases.find((r) => !r.draft && file(r, apk));
    const iphone = releases.find((r) => !r.draft && file(r, ipa));
    if (android) {
      link('apk', file(android, apk));
      text('version', android.tag_name.replace(/^v/, ''));
      text('size', Math.round(file(android, apk).size / 1e6));
    }
    if (iphone) link('ipa', file(iphone, ipa));
  })
  .catch(() => {});
