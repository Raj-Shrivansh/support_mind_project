import { Controller } from "@hotwired/stimulus"

// Phase 6.9 — Generic ApexCharts bar chart.
//
// Mount with:
//   <div data-controller="apex-bar"
//        data-apex-bar-categories-value='["Sun","Mon",...]'
//        data-apex-bar-series-value='[12, 3, 8, ...]'
//        data-apex-bar-accent-last-value="true"
//        data-apex-bar-height-value="160"></div>
//
// Lazy-loads `apexcharts` via dynamic import so pages without a chart
// pay zero bytes for the library. The chart instance is stashed on
// `this.chart` and torn down in `disconnect()` — important because
// Turbo Drive caches pages on navigation; without destroy() the
// orphaned listeners + DOM would leak.
export default class extends Controller {
  static values = {
    categories:  { type: Array,   default: [] },
    series:      { type: Array,   default: [] },
    seriesName:  { type: String,  default: "Value" },
    accentLast:  { type: Boolean, default: false },
    height:      { type: Number,  default: 160 }
  }

  async connect() {
    const { default: ApexCharts } = await import("apexcharts")
    if (!this.element.isConnected) return  // controller disconnected mid-load

    const baseColor   = "#6366f1"  // brand-500
    const accentColor = "#22d3ee"  // cy-500
    const colors = this.accentLastValue
      ? this.seriesValue.map((_, i, arr) =>
          i === arr.length - 1 ? accentColor : baseColor
        )
      : Array(this.seriesValue.length).fill(baseColor)

    this.chart = new ApexCharts(this.element, {
      chart: {
        type: "bar",
        height: this.heightValue,
        toolbar: { show: false },
        background: "transparent",
        animations: { enabled: true, speed: 350 },
        fontFamily: "inherit"
      },
      theme: { mode: "dark" },
      series: [ { name: this.seriesNameValue, data: this.seriesValue } ],
      xaxis: {
        categories: this.categoriesValue,
        labels: { style: { colors: "#7a7f97", fontSize: "10.5px" } },
        axisBorder: { show: false },
        axisTicks: { show: false }
      },
      yaxis: {
        labels: { style: { colors: "#7a7f97", fontSize: "10.5px" } }
      },
      grid: { borderColor: "#2a2e44", strokeDashArray: 3 },
      plotOptions: {
        bar: { columnWidth: "55%", borderRadius: 4, distributed: true }
      },
      colors,
      legend: { show: false },
      dataLabels: { enabled: false },
      tooltip: {
        theme: "dark",
        y: { formatter: (v) => `${v} ${this.seriesNameValue.toLowerCase()}` }
      }
    })

    await this.chart.render()
  }

  disconnect() {
    if (this.chart) {
      this.chart.destroy()
      this.chart = null
    }
  }
}
