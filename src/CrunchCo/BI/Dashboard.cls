/// IRIS BI (DeepSee) pivots and the "CrunchCo/Monday Morning" dashboard, shipped as code.
/// They are imported into the BI folder manager when this class is compiled; Install() re-imports them.
/// Open: http://localhost:52773/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=CrunchCo/Monday%20Morning.dashboard
Class CrunchCo.BI.Dashboard Extends %DeepSee.UserLibrary.Container
{

ClassMethod Install() As %Status
{
    quit ..%Process()
}

XData Contents [ XMLNamespace = "http://www.intersystems.com/deepsee/library" ]
{
<items>
<pivot xmlns="http://www.intersystems.com/deepsee/library" name="Supplier on-time delivery" folderName="CrunchCo" title="Supplier on-time delivery: kept its promise vs met our need" shared="true" public="true" cubeName="CrunchCoSupplierDelivered" manualMode="true" userMDX="WITH MEMBER [Measures].[Kept its promise] AS '([promise].[H1].[status].&amp;[Kept],[Measures].[%COUNT])/[Measures].[%COUNT]', FORMAT_STRING='##.#%' MEMBER [Measures].[Met our need] AS '([otd].[H1].[status].&amp;[On time],[Measures].[%COUNT])/[Measures].[%COUNT]', FORMAT_STRING='##.#%' SELECT {[Measures].[Kept its promise],[Measures].[Met our need]} ON 0, NON EMPTY [supplier].[H1].[name].Members ON 1 FROM [CrunchCoSupplierDelivered]">
</pivot>
<pivot xmlns="http://www.intersystems.com/deepsee/library" name="Supplier on-time by week" folderName="CrunchCo" title="Supplier on-time delivery by delivery week" shared="true" public="true" cubeName="CrunchCoSupplierDelivered" manualMode="true" userMDX="WITH MEMBER [Measures].[Kept its promise] AS '([promise].[H1].[status].&amp;[Kept],[Measures].[%COUNT])/[Measures].[%COUNT]', FORMAT_STRING='##.#%' MEMBER [Measures].[Met our need] AS '([otd].[H1].[status].&amp;[On time],[Measures].[%COUNT])/[Measures].[%COUNT]', FORMAT_STRING='##.#%' SELECT {[Measures].[Kept its promise],[Measures].[Met our need]} ON 0, NON EMPTY [deliveryDate].[H1].[week].Members ON 1 FROM [CrunchCoSupplierDelivered]">
</pivot>
<pivot xmlns="http://www.intersystems.com/deepsee/library" name="Inventory by expiry" folderName="CrunchCo" title="Inventory units by expiry bucket" shared="true" public="true" cubeName="CrunchCoInventory" manualMode="true" userMDX="SELECT NON EMPTY [expiry].[H1].[bucket].Members ON 0, NON EMPTY [product].[H1].[name].Members ON 1 FROM [CrunchCoInventory] WHERE [Measures].[quantity]">
</pivot>
<pivot xmlns="http://www.intersystems.com/deepsee/library" name="Late store orders" folderName="CrunchCo" title="Store orders by late status" shared="true" public="true" cubeName="CrunchCoSalesOrders" manualMode="true" userMDX="SELECT {[Measures].[%COUNT],[Measures].[orderValue]} ON 0, NON EMPTY [late].[H1].[status].Members ON 1 FROM [CrunchCoSalesOrders]">
</pivot>
<pivot xmlns="http://www.intersystems.com/deepsee/library" name="Revenue by basket" folderName="CrunchCo" title="Revenue by gift basket" shared="true" public="true" cubeName="CrunchCoSalesLines" manualMode="true" userMDX="SELECT [Measures].[revenue] ON 0, NON EMPTY ORDER([product].[H1].[name].Members,[Measures].[revenue],BDESC) ON 1 FROM [CrunchCoSalesLines]">
</pivot>
<pivot xmlns="http://www.intersystems.com/deepsee/library" name="Dock humidity by day" folderName="CrunchCo" title="Estimated dock humidity by day" shared="true" public="true" cubeName="CrunchCoHumidity" manualMode="true" userMDX="SELECT {[Measures].[peakDockRH],[Measures].[avgDockRH],[Measures].[peakOutdoorRH]} ON 0, NON EMPTY [readingTime].[H1].[day].Members ON 1 FROM [CrunchCoHumidity]">
</pivot>
<pivot xmlns="http://www.intersystems.com/deepsee/library" name="Integration errors" folderName="CrunchCo" title="Production errors by item and error type (idea DPI-I-772)" shared="true" public="true" cubeName="CrunchCoIntegrationEvents" manualMode="true" userMDX="SELECT NON EMPTY [severity].[H1].[severity].Members ON 0, NON EMPTY NONEMPTYCROSSJOIN([item].[H1].[item].Members,[signature].[H1].[signature].Members) ON 1 FROM [CrunchCoIntegrationEvents]">
</pivot>
<dashboard xmlns="http://www.intersystems.com/deepsee/library" name="Monday Morning" folderName="CrunchCo" title="CrunchCo Monday Morning (IRIS BI)" shared="true" public="true" snapTo="true" snapGrid="true" gridRows="16" gridCols="12" canResize="true" canModify="true" showTitleBar="true">
  <widget name="otd" type="pivot" subtype="barChart" title="Supplier on time: kept its promise (by the committed date) vs met our need (by the PO requested date)" dataSource="CrunchCo/Supplier on-time delivery.pivot" homeRowL="0" homeColL="0" colSpanL="5" rowSpanL="6" showToolbar="true">
  </widget>
  <widget name="otdWeek" type="pivot" subtype="lineChart" title="Supplier on time by delivery week (kept its promise, met our need)" dataSource="CrunchCo/Supplier on-time by week.pivot" homeRowL="0" homeColL="5" colSpanL="3" rowSpanL="6" showToolbar="true">
  </widget>
  <widget name="expiry" type="pivot" subtype="barChart" title="Inventory units by expiry bucket" dataSource="CrunchCo/Inventory by expiry.pivot" homeRowL="0" homeColL="8" colSpanL="4" rowSpanL="6" showToolbar="true">
  </widget>
  <widget name="late" type="pivot" subtype="pivot" title="Store orders by late status" dataSource="CrunchCo/Late store orders.pivot" homeRowL="6" homeColL="0" colSpanL="4" rowSpanL="6" showToolbar="true">
  </widget>
  <widget name="revenue" type="pivot" subtype="barChart" title="Revenue by gift basket" dataSource="CrunchCo/Revenue by basket.pivot" homeRowL="6" homeColL="4" colSpanL="4" rowSpanL="6" showToolbar="true">
  </widget>
  <widget name="humidity" type="pivot" subtype="lineChart" title="Estimated dock humidity by day" dataSource="CrunchCo/Dock humidity by day.pivot" homeRowL="6" homeColL="8" colSpanL="4" rowSpanL="6" showToolbar="true">
  </widget>
  <widget name="integration" type="pivot" subtype="pivot" title="Production errors by item and error type (last 7 days)" dataSource="CrunchCo/Integration errors.pivot" homeRowL="12" homeColL="0" colSpanL="12" rowSpanL="4" showToolbar="true">
  </widget>
</dashboard>
</items>
}

}
