/// SQL view CrunchCo_BI.WhomToCall for external BI tools: one row per supplier, ranked by the dashboard's own call
/// rule (CrunchCo.BI.SQL.CallAction / CallPriority, thresholds from the SCO KPI definitions), with both
/// percentages, the late trucks still on the road (ETA after the supplier's promise), how many of them are
/// already past the date we needed, and their units and value at purchase cost (CrunchCo.API.Cost.Suppliers).
Class CrunchCo.BI.WhomToCall [ ClassType = view, CompileAfter = (CrunchCo.BI.SQL, CrunchCo.BI.SupplierShipment), DdlAllowed, Not ProcedureBlock, SqlTableName = WhomToCall, ViewQuery = {
SELECT ROW_NUMBER() OVER (ORDER BY CrunchCo_BI.CallPriority(t.KeptPct, t.NeedPct) DESC, t.KeptPct, t.Supplier) AS CallRank,
  t.Supplier,
  CrunchCo_BI.CallAction(t.KeptPct, t.NeedPct) AS Action,
  CAST(CrunchCo_BI.CallPriority(t.KeptPct, t.NeedPct) AS NUMERIC(6,2)) AS Priority,
  CAST(t.KeptPct AS NUMERIC(5,1)) AS KeptPct, CAST(t.NeedPct AS NUMERIC(5,1)) AS NeedPct, t.Delivered, t.KeptPromise, t.MetNeed,
  t.LateTrucksOnRoad, t.PastOurNeedDate, t.UnitsOnLateTrucks, ROUND(t.ValueOnLateTrucks, 0) AS ValueOnLateTrucks, t.FirstNeedDate
FROM (
  SELECT %EXACT(Supplier) AS Supplier,
    ROUND(100.0 * SUM(KeptPromise) / NULLIF(SUM(Delivered), 0), 1) AS KeptPct,
    ROUND(100.0 * SUM(MetNeed) / NULLIF(SUM(Delivered), 0), 1) AS NeedPct,
    SUM(Delivered) AS Delivered, SUM(KeptPromise) AS KeptPromise, SUM(MetNeed) AS MetNeed,
    SUM(LateOnRoad) AS LateTrucksOnRoad, SUM(PastNeedDate) AS PastOurNeedDate,
    SUM(CASE WHEN LateOnRoad = 1 THEN Units ELSE 0 END) AS UnitsOnLateTrucks,
    SUM(CASE WHEN LateOnRoad = 1 THEN ValueUSD ELSE 0 END) AS ValueOnLateTrucks,
    CAST(MIN(CASE WHEN LateOnRoad = 1 THEN Needed END) AS DATE) AS FirstNeedDate
  FROM CrunchCo_BI.SupplierShipment
  GROUP BY %EXACT(Supplier)
) t
} ]
{

}
