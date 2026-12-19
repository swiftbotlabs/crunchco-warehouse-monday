/// Audit trail of every write-back request from the dashboard (also the rejected ones):
/// who, when, what, on which object, the outcome and the HTTP status we answered.
Class CrunchCo.Data.ActionLog Extends %Persistent [ SqlTableName = ActionLog ]
{

/// UTC time of the request (ODBC).
Property loggedAt As %TimeStamp [ InitialExpression = {$zdatetime($ztimestamp, 3, , 3)} ];

/// IRIS user that made the request.
Property userName As %String(MAXLEN = 160) [ InitialExpression = {$username} ];

/// closeIssue | draftPurchaseOrder
Property action As %String(MAXLEN = 40);

/// SCO issue uid or item id.
Property target As %String(MAXLEN = 256);

/// done | already | rejected | error
Property outcome As %String(MAXLEN = 20);

Property httpStatus As %Integer;

/// What happened, e.g. the SCO purchase order uid or the error code.
Property detail As %String(MAXLEN = 600);

/// The request body as received (capped).
Property request As %String(MAXLEN = 1200);

Index TargetIdx On (action, target);

ClassMethod Add(action As %String, target As %String, outcome As %String, httpStatus As %Integer, detail As %String = "", request As %String = "") As %Status
{
    set l = ..%New()
    set l.action = $extract(action, 1, 40), l.target = $extract(target, 1, 256), l.outcome = outcome, l.httpStatus = +httpStatus
    set l.detail = $extract(detail, 1, 600), l.request = $extract(request, 1, 1200)
    quit l.%Save()
}

Storage Default
{
<Data name="ActionLogDefaultData">
<Value name="1">
<Value>%%CLASSNAME</Value>
</Value>
<Value name="2">
<Value>loggedAt</Value>
</Value>
<Value name="3">
<Value>userName</Value>
</Value>
<Value name="4">
<Value>action</Value>
</Value>
<Value name="5">
<Value>target</Value>
</Value>
<Value name="6">
<Value>outcome</Value>
</Value>
<Value name="7">
<Value>httpStatus</Value>
</Value>
<Value name="8">
<Value>detail</Value>
</Value>
<Value name="9">
<Value>request</Value>
</Value>
</Data>
<DataLocation>^CrunchCo.Data.ActionLogD</DataLocation>
<DefaultData>ActionLogDefaultData</DefaultData>
<IdLocation>^CrunchCo.Data.ActionLogD</IdLocation>
<IndexLocation>^CrunchCo.Data.ActionLogI</IndexLocation>
<StreamLocation>^CrunchCo.Data.ActionLogS</StreamLocation>
<Type>%Storage.Persistent</Type>
}

}
