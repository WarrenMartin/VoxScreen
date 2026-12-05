(() => {
  // 1. Theme toggle (Light default, Dark optional — plain text label, no emojis)
  const root = document.documentElement;
  const savedTheme = localStorage.getItem("vs-theme");
  if (savedTheme === "dark" || savedTheme === "light") {
    root.setAttribute("data-theme", savedTheme);
  }

  document.querySelectorAll("[data-theme-toggle]").forEach((btn) => {
    const sync = () => {
      const isDark = root.getAttribute("data-theme") === "dark";
      btn.textContent = isDark ? "Light" : "Dark";
      btn.setAttribute("aria-label", isDark ? "Switch to light mode" : "Switch to dark mode");
    };
    sync();
    btn.addEventListener("click", () => {
      const next = root.getAttribute("data-theme") === "dark" ? "light" : "dark";
      root.setAttribute("data-theme", next);
      localStorage.setItem("vs-theme", next);
      sync();
    });
  });

  // 2. Synchronized OS tabs (macOS / Windows)
  const applyOs = (os) => {
    document.querySelectorAll(".tabs[data-sync='os']").forEach((group) => {
      group.querySelectorAll(".tab-btn").forEach((b) => {
        b.classList.toggle("active", b.dataset.tab === os);
      });
      group.querySelectorAll(".tab-panel").forEach((p) => {
        p.classList.toggle("active", p.dataset.panel === os);
      });
    });
  };

  document.querySelectorAll(".tabs").forEach((group) => {
    group.querySelectorAll(".tab-btn").forEach((btn) => {
      btn.addEventListener("click", () => {
        const target = btn.dataset.tab;
        if (group.dataset.sync === "os") {
          localStorage.setItem("vs-os", target);
          applyOs(target);
        } else {
          group.querySelectorAll(".tab-btn").forEach((b) => b.classList.toggle("active", b === btn));
          group.querySelectorAll(".tab-panel").forEach((p) => {
            p.classList.toggle("active", p.dataset.panel === target);
          });
        }
      });
    });
  });

  const savedOs = localStorage.getItem("vs-os");
  if (savedOs === "macos" || savedOs === "windows") {
    applyOs(savedOs);
  } else if (navigator.userAgent && /Windows/i.test(navigator.userAgent)) {
    applyOs("windows");
  }

  // 3. Copy buttons for code blocks
  document.querySelectorAll("pre").forEach((pre) => {
    if (pre.closest(".code-wrap")) return;
    const wrap = document.createElement("div");
    wrap.className = "code-wrap";
    pre.parentNode.insertBefore(wrap, pre);
    wrap.appendChild(pre);

    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = "copy-btn";
    btn.textContent = "Copy";
    btn.addEventListener("click", async () => {
      try {
        await navigator.clipboard.writeText(pre.innerText.trim());
        btn.textContent = "Copied";
        btn.classList.add("copied");
        setTimeout(() => {
          btn.textContent = "Copy";
          btn.classList.remove("copied");
        }, 1500);
      } catch {
        btn.textContent = "Error";
        setTimeout(() => (btn.textContent = "Copy"), 1500);
      }
    });
    wrap.appendChild(btn);
  });

  // 4. Mobile sidebar toggle
  const sidebar = document.querySelector(".sidebar");
  const menuBtn = document.querySelector("[data-sidebar-toggle]");
  if (sidebar && menuBtn) {
    menuBtn.addEventListener("click", () => sidebar.classList.toggle("open"));
    sidebar.querySelectorAll("a").forEach((a) => {
      a.addEventListener("click", () => sidebar.classList.remove("open"));
    });
  }

  // 5. Sidebar filter
  const filterInput = document.querySelector("#sidebar-filter");
  if (filterInput && sidebar) {
    filterInput.addEventListener("input", () => {
      const q = filterInput.value.trim().toLowerCase();
      sidebar.querySelectorAll(".sidebar-group").forEach((group) => {
        let count = 0;
        group.querySelectorAll("li").forEach((li) => {
          const match = !q || li.textContent.toLowerCase().includes(q);
          li.style.display = match ? "" : "none";
          if (match) count += 1;
        });
        group.style.display = count > 0 ? "" : "none";
      });
    });
  }

  // 6. Active section scrollspy
  const sections = Array.from(document.querySelectorAll(".doc-section[id]"));
  const links = Array.from(document.querySelectorAll(".sidebar-list a[href^='#']"));
  if (sections.length && links.length) {
    const activate = (id) => {
      links.forEach((a) => a.classList.toggle("active", a.getAttribute("href") === `#${id}`));
    };
    const obs = new IntersectionObserver(
      (entries) => {
        const vis = entries
          .filter((e) => e.isIntersecting)
          .sort((a, b) => a.boundingClientRect.top - b.boundingClientRect.top);
        if (vis.length) activate(vis[0].target.id);
      },
      { rootMargin: "-12% 0px -75% 0px", threshold: 0.01 }
    );
    sections.forEach((s) => obs.observe(s));
  }

  // 7. Hydrate latest GitHub Release download links dynamically (graceful fallback to /releases/latest)
  const macBtn = document.querySelector("#dl-macos-btn");
  const winZipBtn = document.querySelector("#dl-win-zip-btn");
  const winExeBtn = document.querySelector("#dl-win-exe-btn");
  const releaseTagEl = document.querySelector("#latest-release-tag");

  if (macBtn || winZipBtn || winExeBtn) {
    fetch("https://api.github.com/repos/WarrenMartin/VoxScreen/releases/latest", {
      headers: { Accept: "application/vnd.github+json" },
    })
      .then((res) => (res.ok ? res.json() : null))
      .then((rel) => {
        if (!rel || !Array.isArray(rel.assets)) return;
        if (releaseTagEl && rel.tag_name) {
          releaseTagEl.textContent = rel.tag_name;
        }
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
          winExeBtn.textContent = `Download .exe`;
        }
      })
      .catch(() => {});
  }
})();
