/// Production error stats (idea DPI-I-772): error signatures and the 24 h grouping.
/// Writes a few rows to the event log under the item name "ZTEST Item" and removes them afterwards.
Class CrunchCo.Tests.Integration Extends %UnitTest.TestCase
{

Parameter ITEM = "ZTEST Item";

Method OnBeforeAllTests() As %Status
{
    do ..Cleanup()
    quit $$$OK
}

Method OnAfterAllTests() As %Status
{
    do ..Cleanup()
    do ##class(CrunchCo.BI.Util).RefreshIntegrationCube(1)
    quit $$$OK
}

ClassMethod Cleanup()
{
    set item = ..#ITEM
    &sql(DELETE FROM Ens_Util.Log WHERE ConfigName = :item)
}

ClassMethod AddLog(type As %Integer, text As %String, hoursAgo As %Integer = 0) As %Status
{
    set l = ##class(Ens.Util.Log).%New()
    set l.ConfigName = ..#ITEM, l.Type = type, l.Text = text, l.SourceClass = "CrunchCo.Tests.Integration", l.SourceMethod = "AddLog"
    set now = $ztimestamp, secs = $piece(now, ",") * 86400 + ($piece(now, ",", 2) \ 1) - (hoursAgo * 3600)
    set l.TimeLogged = $zdatetime((secs \ 86400)_","_(secs # 86400), 3)
    quit l.%Save()
}

Method TestSignature()
{
    set u = "CrunchCo.BI.Util"
    set a = $classmethod(u, "ErrorSignature", "ERROR #6059: Unable to open TCP/IP socket to server weather.invalid:443")
    set b = $classmethod(u, "ErrorSignature", "ERROR #6059: Unable to open TCP/IP socket to server weather.invalid:8443")
    do $$$AssertEquals(a, b, "port numbers do not split a signature")
    do $$$AssertTrue(a [ "#6059", "the error code is kept: "_a)
    set c = $classmethod(u, "ErrorSignature", "Order 'SO-1001' failed for id 3f2a9c1e-1111-2222-3333-444455556666")
    set d = $classmethod(u, "ErrorSignature", "Order 'SO-2002' failed for id 9b7c0d2e-aaaa-bbbb-cccc-ddddeeeeffff")
    do $$$AssertEquals(c, d, "quoted values and GUIDs do not split a signature")
    // control: genuinely different errors stay apart
    do $$$AssertNotEquals(a, c, "different errors keep different signatures")
    do $$$AssertEquals($classmethod(u, "ErrorSignature", ""), "(no text)", "empty text")
    do $$$AssertTrue($length($classmethod(u, "ErrorSignature", $translate($justify("", 5000), " ", "x"))) <= 120, "long text is capped")
}

Method TestGroupingLast24h()
{
    do ..AddLog(2, "ERROR #6059: Unable to open TCP/IP socket to server x.invalid:443")
    do ..AddLog(2, "ERROR #6059: Unable to open TCP/IP socket to server x.invalid:444")
    do ..AddLog(2, "ERROR #6059: Unable to open TCP/IP socket to server x.invalid:445")
    do ..AddLog(3, "Fell back to the recorded file")
    do ..AddLog(4, "Info lines are not counted")
    do ..AddLog(2, "An old error outside the window", 30)
    set ig = ##class(CrunchCo.API.Monday).Integration(24)
    set mine = [], it = ig.groups.%GetIterator()
    while it.%GetNext(, .g) { do:g.item=..#ITEM mine.%Push(g) }
    do $$$AssertEquals(mine.%Size(), 2, "3 socket errors -> 1 group, plus 1 warning group; info and old rows left out")
    do:mine.%Size() $$$AssertEquals(mine.%Get(0).count, 3, "the error group counts 3")
    do:mine.%Size() $$$AssertEquals(mine.%Get(0).severity, "Error", "errors are listed first")
    do $$$AssertTrue(ig.errors >= 3, "error total includes ours: "_ig.errors)
    // the cube and the SCO KPI see the same errors
    do ##class(CrunchCo.BI.Util).RefreshIntegrationCube(1)
    set rs = ##class(%DeepSee.ResultSet).%ExecuteDirect("SELECT [Measures].[%COUNT] ON 0 FROM [CrunchCoIntegrationEvents] WHERE ([item].[H1].[item].&["_..#ITEM_"],[severity].[H1].[severity].&[Error],[age].[H1].[age].&[Last 24 h])")
    do $$$AssertEquals(rs.%GetOrdinalValue(1), 3, "cube: 3 errors for the test item in the last 24 h")
}

}
