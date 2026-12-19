/// Runs the CrunchCo unit tests without loading files and exits non-zero on any failure:
///   iris session IRIS -U SC '##class(CrunchCo.Tests.Run).Main()'
Class CrunchCo.Tests.Run
{

Parameter CASES = "CrunchCo.Tests.Lots,CrunchCo.Tests.Humidity,CrunchCo.Tests.Integration,CrunchCo.Tests.Suppliers,CrunchCo.Tests.WriteBack,CrunchCo.Tests.Cost,CrunchCo.Tests.BI,CrunchCo.Tests.Outlook";

/// Returns the number of failed assertions (or errors); -1 if no assertion ran.
ClassMethod All() As %Integer
{
    set passed = 0, failed = 0
    // the test classes are already compiled; the manager only needs an existing root directory
    set dir = ##class(%File).NormalizeDirectory(##class(%File).ManagerDirectory()_"crunchco-unittest")
    do ##class(%File).CreateDirectoryChain(dir)
    set ^UnitTestRoot = dir
    for i=1:1:$length(..#CASES, ",") {
        set case = $piece(..#CASES, ",", i)
        do ##class(%UnitTest.Manager).DebugRunTestCase("", case, "/nodelete/noload")
        set id = $order(^UnitTest.Result(""), -1)
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT a.Status, COUNT(*) AS n FROM %UnitTest_Result.TestAssert a WHERE a.TestMethod->TestCase->TestSuite->TestInstance = ? GROUP BY a.Status", id)
        while rs.%Next() { if rs.Status = 1 { set passed = passed + rs.n } else { set failed = failed + rs.n } }
        // a method that throws is recorded as an error on the method, not as an assertion
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM %UnitTest_Result.TestMethod m WHERE m.TestCase->TestSuite->TestInstance = ? AND m.Status = 0", id)
        if rs.%Next() set failed = failed + rs.n
        // a failed OnBeforeAllTests (fixture) is recorded on the test case only, and no method runs
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM %UnitTest_Result.TestCase c WHERE c.TestSuite->TestInstance = ? AND c.Status = 0 AND NOT EXISTS (SELECT 1 FROM %UnitTest_Result.TestMethod m WHERE m.TestCase = c.ID)", id)
        if rs.%Next() && rs.n { set failed = failed + rs.n  write !, "FAILED: ", case, " (test case error, e.g. its fixture)", ! }
        // a case that ran no assertion at all is a failure too
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM %UnitTest_Result.TestAssert a WHERE a.TestMethod->TestCase->TestSuite->TestInstance = ?", id)
        if rs.%Next() && (rs.n = 0) { set failed = failed + 1  write !, "FAILED: ", case, " ran no assertion", ! }
    }
    write !, "CRUNCHCO TESTS: ", passed, " assertions passed, ", failed, " failed", !
    quit $select(passed = 0: -1, 1: failed)
}

ClassMethod Main()
{
    set rc = ..All()
    do $system.Process.Terminate(, $select(rc = 0: 0, 1: 1))
}

}
