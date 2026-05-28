import { Controller } from "@hotwired/stimulus"

// Phase 6.9 — Generic ApexCharts line / area chart.
//
// Mount with:
//   <div data-controller="apex-line"
//        data-apex-line-categories-value='["Mon","Tue",...]'
//        data-apex-line-series-value='[12.5, null, 8.1, ...]'
//        data-apex-line-series-name-value="Median FRT"
//        data-apex-line-y-suffix-value="min"
//        data-apex-line-color-value="#22d3ee"
//        data-apex-line-height-value="180"></div>
//
// `null` values in the series render as a broken-line gap (ApexCharts
// option `connectNulls: false`). That's the honest visualization for
// "no activity that day" — connecting nulls to zero would imply a 0
// median FRT or 0% AI resolution, which would lie.
export default class extends Controller {
  static values = {
    categories: { type: Array,  default: [] },
    series:     { type: Array,  default: [] },
    seriesName: { type: String, default: "Value" },
    ySuffix:    { type: String, default: "" },
    color:      { type: String, default: "#22d3ee" },  // cy-500
    height:     { type: Number, default: 180 }
  }

  async connect() {
    const { default: ApexCharts } = await import("apexcharts")
    if (!this.element.isConnected) return

    const suffix = this.ySuffixValue

    this.chart = new ApexCharts(this.element, {
      chart: {
        type: "area",
        height: this.heightValue,
        toolbar: { show: false },
        background: "transparent",
        fontFamily: "inherit",
        animations: { enabled: true, speed: 350 },
        zoom: { enabled: false },
        sparkline: { enabled: false }
      },
      theme: { mode: "dark" },
      series: [ { name: this.seriesNameValue, data: this.seriesValue } ],
      colors: [ this.colorValue ],
      stroke: { curve: "smooth", width: 2.5 },
      fill: {
        type: "gradient",
        gradient: {
          shadeIntensity: 0.4, opacityFrom: 0.35, opacityTo: 0.0,
          stops: [ 0, 100 ]
        }
      },
      markers: {
        size: 4, colors: [ this.colorValue ],
        strokeColors: "#0f1117", strokeWidth: 2,
        hover: { size: 6 }
      },
      xaxis: {
        categories: this.categoriesValue,
        labels: { style: { colors: "#7a7f97", fontSize: "10.5px" } },
        axisBorder: { show: false },
        axisTicks: { show: false }
      },
      yaxis: {
        labels: {
          style: { colors: "#7a7f97", fontSize: "10.5px" },
          formatter: (v) => v == null ? "" : `${v}${suffix}`
        }
      },
      grid: { borderColor: "#2a2e44", strokeDashArray: 3 },
      legend: { show: false },
      dataLabels: { enabled: false },
      connectNulls: false,
      tooltip: {
        theme: "dark",
        y: {
          formatter: (v) =>
            v == null ? "—" : `${v}${suffix}`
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
