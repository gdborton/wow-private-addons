const { contextBridge, ipcRenderer } = require("electron");

contextBridge.exposeInMainWorld("remote", {
  state: () => ipcRenderer.invoke("remote-state"),
  press: () => ipcRenderer.invoke("remote-press"),
  turnLeft: () => ipcRenderer.invoke("remote-left"),
  setLog: (logPath) => ipcRenderer.invoke("remote-log", logPath),
  onUpdate: (fn) => ipcRenderer.on("remote-update", (_event, state) => fn(state)),
});
