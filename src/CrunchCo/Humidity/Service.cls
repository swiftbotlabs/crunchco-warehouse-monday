/// Business service: on a timer (CallInterval, default 1 hour), asks the humidity process to ingest weather.
Class CrunchCo.Humidity.Service Extends Ens.BusinessService
{

Parameter ADAPTER = "Ens.InboundAdapter";

/// "live" or "recorded"
Property Source As %String(VALUELIST = ",live,recorded") [ InitialExpression = "live" ];

Property Target As %String [ InitialExpression = "CrunchCo Humidity Process" ];

Parameter SETTINGS = "Source:Basic,Target:Basic";

Method OnProcessInput(pInput As %RegisteredObject, Output pOutput As %RegisteredObject) As %Status
{
    set req = ##class(CrunchCo.Humidity.FetchRequest).%New()
    set req.Source = $select($isobject($get(pInput)) && pInput.%IsA("CrunchCo.Humidity.FetchRequest"): pInput.Source, 1: ..Source)
    quit ..SendRequestSync(..Target, req, .pOutput, 60)
}

}
