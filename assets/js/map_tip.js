// Hover tooltip for the municipality map: "Name / Ver resumos | Ainda sem resumos".
// Pointer only; touch relies on the selection note instead.
export const MapTip = {
  mounted() {
    const tip = document.getElementById("municipality-tip")
    this.onMove = (e) => {
      const el = e.target.closest && e.target.closest("[data-name]")
      if (!el || e.pointerType === "touch") { tip.hidden = true; return }
      const r = this.el.getBoundingClientRect()
      tip.textContent = ""
      tip.append(el.dataset.name)
      const small = document.createElement("small")
      small.textContent = el.dataset.status
      tip.append(small)
      tip.style.left = `${e.clientX - r.left}px`
      tip.style.top = `${e.clientY - r.top}px`
      tip.hidden = false
    }
    this.onLeave = () => { tip.hidden = true }
    this.el.addEventListener("pointermove", this.onMove)
    this.el.addEventListener("pointerleave", this.onLeave)
  },
  destroyed() {
    this.el.removeEventListener("pointermove", this.onMove)
    this.el.removeEventListener("pointerleave", this.onLeave)
  }
}
