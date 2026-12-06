/// An API error with an HTTP status and a stable machine-readable code.
Class CrunchCo.API.Error Extends %Exception.AbstractException
{

Property HttpStatus As %String;

Property ErrorCode As %String;

Property Details As %DynamicObject;

ClassMethod Throw(httpStatus As %String, code As %String, message As %String, details As %DynamicObject = "")
{
    set e = ..%New(message)
    set e.HttpStatus = httpStatus, e.ErrorCode = code, e.Details = details
    throw e
}

Method ToJSON() As %DynamicObject
{
    set o = {"error":{"code":(..ErrorCode), "message":(..Name)}}
    if $isobject(..Details) && ..Details.%Size() set o.error.details = ..Details
    quit o
}

}
