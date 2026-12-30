// Shows "Home/openclaw" in place of the session's long internal path.
document.addEventListener("DOMContentLoaded", () => {
  const path = decodeURIComponent(location.pathname)
    .replace(/^\/app_proxy\/[^/]+/, "Home").replace(/\/$/, "");
  document.title = path;
  document.getElementById("indextitle").textContent = path;
  // Nothing above the home folder is served.
  if (path === "Home") {
    document.querySelector('#indexlist a[href="/app_proxy/"]')
      ?.closest("tr").remove();
  }
});
