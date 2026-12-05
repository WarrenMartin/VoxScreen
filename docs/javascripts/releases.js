(() => {
  const hydrateReleaseLinks = () => {
    const macBtn = document.querySelector("#dl-macos");
    const winZipBtn = document.querySelector("#dl-win-zip");
    const winExeBtn = document.querySelector("#dl-win-exe");
    const versionEl = document.querySelector("#vs-latest-version");

    if (!macBtn && !winZipBtn && !winExeBtn && !versionEl) return;

    fetch("https://api.github.com/repos/WarrenMartin/VoxScreen/releases/latest", {
      headers: { Accept: "application/vnd.github+json" },
    })
      .then((res) => (res.ok ? res.json() : null))
      .then((rel) => {
        if (!rel) return;
        if (versionEl && rel.tag_name) {
          versionEl.textContent = `Latest Release: ${rel.tag_name}`;
        }
        if (!Array.isArray(rel.assets)) return;
        const dmg = rel.assets.find((a) => /\.dmg$/i.test(a.name));
        const winZip = rel.assets.find((a) => /windows.*\.zip$/i.test(a.name));
        const winExe = rel.assets.find((a) => /windows.*\.exe$/i.test(a.name));

        if (macBtn && dmg) {
          macBtn.href = dmg.browser_download_url;
          macBtn.textContent = `Download ${dmg.name}`;
        }
        if (winZipBtn && winZip) {
          winZipBtn.href = winZip.browser_download_url;
          winZipBtn.textContent = `Download ${winZip.name}`;
        }
        if (winExeBtn && winExe) {
          winExeBtn.href = winExe.browser_download_url;
          winExeBtn.textContent = `Standalone .exe`;
        }
      })
      .catch(() => {});
  };

  // Support MkDocs Material instant navigation
  if (typeof document$ !== "undefined" && document$.subscribe) {
    document$.subscribe(hydrateReleaseLinks);
  } else {
    document.addEventListener("DOMContentLoaded", hydrateReleaseLinks);
  }
})();
