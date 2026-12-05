(() => {
  const formatBytes = (bytes) => {
    if (!Number.isFinite(bytes) || bytes <= 0) return "";
    if (bytes >= 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
    if (bytes >= 1024) return `${Math.round(bytes / 1024)} KB`;
    return `${bytes} B`;
  };

  const hydrateReleaseTable = () => {
    const macLink = document.querySelector("#dl-macos");
    const winZipLink = document.querySelector("#dl-win-zip");
    const winExeLink = document.querySelector("#dl-win-exe");
    const sumsLink = document.querySelector("#dl-sums");

    if (!macLink && !winZipLink && !winExeLink && !sumsLink) return;

    fetch("https://api.github.com/repos/WarrenMartin/VoxScreen/releases/latest", {
      headers: { Accept: "application/vnd.github+json" },
    })
      .then((res) => (res.ok ? res.json() : null))
      .then((rel) => {
        if (!rel || !Array.isArray(rel.assets)) return;

        const updateRow = (linkEl, asset) => {
          if (!linkEl || !asset) return;
          linkEl.href = asset.browser_download_url;
          const row = linkEl.closest("tr");
          if (!row) return;
          const cells = row.querySelectorAll("td");
          if (cells.length >= 4) {
            const nameCode = cells[2].querySelector("code");
            if (nameCode) nameCode.textContent = asset.name;
            const sizeCode = cells[3].querySelector("code");
            const sz = formatBytes(asset.size);
            if (sizeCode && sz) sizeCode.textContent = sz;
          }
        };

        updateRow(macLink, rel.assets.find((a) => /\.dmg$/i.test(a.name)));
        updateRow(winZipLink, rel.assets.find((a) => /windows.*\.zip$/i.test(a.name)));
        updateRow(winExeLink, rel.assets.find((a) => /windows.*\.exe$/i.test(a.name)));
        updateRow(sumsLink, rel.assets.find((a) => /SHA256SUMS\.txt$/i.test(a.name)));
      })
      .catch(() => {});
  };

  if (typeof document$ !== "undefined" && document$.subscribe) {
    document$.subscribe(hydrateReleaseTable);
  } else {
    document.addEventListener("DOMContentLoaded", hydrateReleaseTable);
  }
})();
