/// Business process: gets weather from the Open-Meteo operation (live mode; the recorded file when
/// the live call fails) or from the demo replay file (demo mode), stores the readings, finds damp spells and
/// creates or updates SCO issues, then refreshes the humidity cube.
Class CrunchCo.Humidity.Process Extends Ens.BusinessProcess [ ClassType = persistent ]
{

/// Config name of the Open-Meteo operation.
Property WeatherTarget As %String [ InitialExpression = "CrunchCo Open-Meteo" ];

Parameter SETTINGS = "WeatherTarget:Basic";

Method OnRequest(pRequest As CrunchCo.Humidity.FetchRequest, Output pResponse As Ens.StringResponse) As %Status
{
    set source = pRequest.Source, payload = "", fetchedAt = ""
    if (source = "auto") || (source = "") set source = ##class(CrunchCo.Config).WeatherMode()
    if source = "demo" {
        set sc = ##class(CrunchCo.Humidity.Pipeline).ReadDemo(.payload, .fetchedAt)
        quit:$$$ISERR(sc) sc
    }
    if source = "live" {
        set sc = ..SendRequestSync(..WeatherTarget, pRequest, .weather, 30)
        if $$$ISOK(sc) && $isobject($get(weather)) {
            set payload = weather.Payload.Read(2000000), fetchedAt = weather.FetchedAt
        } else {
            $$$LOGWARNING("Open-Meteo unavailable, using the recorded weather file: "_$system.Status.GetErrorText(sc))
            set source = "recorded"
        }
    }
    if source = "recorded" {
        set sc = ##class(CrunchCo.Humidity.Pipeline).ReadRecorded(.payload, .fetchedAt)
        quit:$$$ISERR(sc) sc
    }
    try {
        set summary = ##class(CrunchCo.Humidity.Pipeline).Ingest(payload, source, fetchedAt)
    } catch ex {
        quit
    }
    if '$data(summary) quit ex.AsStatus()
    $$$LOGINFO("Humidity ingest: "_summary.%ToJSON())
    set pResponse = ##class(Ens.StringResponse).%New(summary.%ToJSON())
    quit $$$OK
}

Storage Default
{
<Data name="ProcessDefaultData">
<Subscript>"Process"</Subscript>
<Value name="1">
<Value>WeatherTarget</Value>
</Value>
</Data>
<DefaultData>ProcessDefaultData</DefaultData>
<Type>%Storage.Persistent</Type>
}

}
