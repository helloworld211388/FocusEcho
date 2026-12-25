(() => {
  if (window !== window.top || location.href !== 'https://focusecho.localhost/index.html') return
  const pending = new Map()
  window.focusEchoHost = Object.freeze({
    postMessage: (body) => new Promise((resolve, reject) => {
      const request = crypto.randomUUID()
      pending.set(request, { resolve, reject })
      window.ipc.postMessage(JSON.stringify({ request, body }))
    }),
  })
  window.focusEchoReply = (request, value, error) => {
    const task = pending.get(request)
    if (!task) return
    pending.delete(request)
    if (error) task.reject(new Error(error))
    else task.resolve(value)
  }
})()
