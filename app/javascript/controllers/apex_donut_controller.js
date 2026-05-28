import { Controller } from "@hotwired/stimulus"

// Phase 6.9 — Generic ApexCharts donut chart.
//
// Mount with:
//   <div data-controller="apex-donut"
//        data-apex-donut-labels-value='["Live chat","Email",...]'
//        data-apex-donut-series-value='[12, 3, 8, 5, 0]'
//        data-apex-donut-colors-value='["#22d3ee","#6366f1",...]'
//        data-apex-donut-total-label-value="conversations"></div>
//
// Empty-state behavior: if every series value is 0, we still render
// the donut shape (with a single gray segment so the geometry doesn't
// collapse), and the center label says "0". This matches the inline-
// SVG empty-state behavior from 4.5.5.
export default class extends Controller {
  static values = {
    labels:     { type: Array,  default: [] },
    series:     { type: Array,  default: [] },
    colors:     { type: Array,  default: [] },
    totalLabel: { type: String, default: "total" },
    height:     { type: Number, default: 200 }
  }

  async connect() {
    const { default: ApexCharts } = await import("apexcharts")
    if (!this.element.isConnected) return

    const total = this.seriesValue.reduce((a, b) => a + b, 0)
    const isEmpty = total === 0

    // Apex won't render a donut where every series value is 0 — it
    // throws "no data". Substitute a single phantom value so the
    // ring still draws, and we'll hide the tooltip + legend below.
    const series = isEmpty ? [ 1 ] : this.seriesValue
    const labels = isEmpty ? [ "No data" ] : this.labelsValue
    const colors = isEmpty ? [ "#2f3346" ] : this.colorsValue

    this.chart = new ApexCharts(this.element, {
      chart: {
        type: "donut",
        height: this.heightValue,
        background: "transparent",
        fontFamily: "inherit",
        animations: { enabled: !isEmpty, speed: 350 }
      },
      theme: { mode: "dark" },
      series,
      labels,
      colors,
      stroke: { width: 2, colors: [ "#0f1117" ] },  // ink-900 ring gaps
      legend: { show: false },
      dataLabels: { enabled: false },
      tooltip: {
        enabled: !isEmpty,
        theme: "dark",
        y: { formatter: (v) => `${v}` }
      },
      plotOptions: {
        pie: {
          donut: {
            size: "72%",
            labels: {
              show: true,
              name:  { show: true, color: "#7a7f97", fontSize: "10.5px",
                       offsetY: 18, formatter: () => this.totalLabelValue },
              value: { show: true, color: "#e3e6f3", fontSize: "18px",
                       fontWeight: 600, offsetY: -10,
                       formatter: () => String(total) },
              total: { show: true, showAlways: true, color: "#e3e6f3",
                       fontSize: "18px", fontWeight: 600,
                       label: "", formatter: () => String(total) }
            }
          }
        }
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
