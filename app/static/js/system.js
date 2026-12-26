/* 系统管理：只有两个按钮 —— 立即备份 / 恢复最近备份 */
(function () {
  "use strict";

  const el = {
    backupBtn: document.getElementById("backupBtn"),
    restoreBtn: document.getElementById("restoreBtn"),
    opResult: document.getElementById("opResult"),
    lastBackup: document.getElementById("lastBackup"),
  };

  function showResult(msg, ok) {
    el.opResult.style.display = "";
    el.opResult.className = "result " + (ok ? "ok" : "err");
    el.opResult.textContent = msg;
  }

  async function loadLastBackup() {
    const res = await api("/api/system/backups");
    const rows = (res && res.data && res.data.backups) || [];
    if (!rows.length) {
      el.lastBackup.textContent = "目前还没有备份";
      return;
    }
    const b = rows[0];
    el.lastBackup.textContent = "最近备份：" + b.modified_at;
  }

  async function doBackup() {
    el.backupBtn.disabled = true;
    el.backupBtn.textContent = "备份中…";
    const res = await api("/api/system/backup", { method: "POST", body: {} });
    el.backupBtn.disabled = false;
    el.backupBtn.textContent = "立即备份";
    if (!res.ok) {
      showResult(res.msg || "备份失败", false);
      toast("备份失败");
      return;
    }
    showResult("备份成功", true);
    toast("备份成功");
    await loadLastBackup();
  }

  async function doRestore() {
    if (!window.confirm("确认恢复到最近一次备份？最近备份之后新增或修改的数据会丢失。")) return;
    el.restoreBtn.disabled = true;
    el.restoreBtn.textContent = "恢复中…";
    const res = await api("/api/system/restore-latest", { method: "POST", body: {} });
    el.restoreBtn.disabled = false;
    el.restoreBtn.textContent = "恢复最近备份";
    if (!res.ok) {
      showResult(res.msg || "恢复失败", false);
      toast("恢复失败");
      return;
    }
    showResult("恢复成功，已回到最近一次备份的数据", true);
    toast("恢复成功");
    await loadLastBackup();
  }

  el.backupBtn.addEventListener("click", doBackup);
  el.restoreBtn.addEventListener("click", doRestore);
  loadLastBackup();
})();