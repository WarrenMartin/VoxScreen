(() => {
  const formatBytes = (bytes) => {
    if (!Number.isFinite(bytes) || bytes <= 0) return "";
    if (bytes >= 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
    return `${Math.round(bytes / 1024)} KB`;
  };

  const hydrateReleaseLinks = () => {
    const macBtn = document.querySelector("#dl-macos");
    const winZipBtn = document.querySelector("#dl-win-zip");
    const winExeBtn = document.querySelector("#dl-win-exe");
    const macMeta = document.querySelector("#vs-mac-meta");
    const winMeta = document.querySelector("#vs-win-meta");
    const versionEl = document.querySelector("#vs-latest-version");

    if (!macBtn && !winZipBtn && !winExeBtn && !versionEl) return;

    fetch("https://api.github.com/repos/WarrenMartin/VoxScreen/releases/latest", {
      headers: { Accept: "application/vnd.github+json" },
    })
      .then((res) => (res.ok ? res.json() : null))
      .then((rel) => {
        if (!rel) return;
        if (versionEl && rel.tag_name) {
          versionEl.textContent = `${rel.tag_name} · MIT License`;
        }
        if (!Array.isArray(rel.assets)) return;

        const dmg = rel.assets.find((a) => /\.dmg$/i.test(a.name));
        const winZip = rel.assets.find((a) => /windows.*\.zip$/i.test(a.name));
        const winExe = rel.assets.find((a) => /windows.*\.exe$/i.test(a.name));

        if (dmg) {
          if (macBtn) macBtn.href = dmg.browser_download_url;
          if (macMeta) {
            const sz = formatBytes(dmg.size);
            macMeta.textContent = sz ? `${dmg.name} · ${sz}` : dmg.name;
          }
        }
        if (winZip) {
          if (winZipBtn) winZipBtn.href = winZip.browser_download_url;
          if (winMeta) {
            const sz = formatBytes(winZip.size);
            winMeta.textContent = sz ? `${winZip.name} · ${sz}` : winZip.name;
          }
        }
        if (winExe && winExeBtn) {
          winExeBtn.href = winExe.browser_download_url;
        }
      })
      .catch(() => {});
  };

  if (typeof document$ !== "undefined" && document$.subscribe) {
    document$.subscribe(hydrateReleaseLinks);
  } else {
    document.addEventListener("DOMContentLoaded", hydrateReleaseLinks);
  }
})();
