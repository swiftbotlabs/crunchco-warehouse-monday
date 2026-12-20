 // Online demo: the limited IRIS user "demo" the gate signs visitors in as. Password from stdin line 1 is
 // substituted by run_demo.sh. Reads = same as superuser; writes = the app's two write-backs only.
 zn "%SYS"
 set res="%DB_SC:RW,%DB_SCSECONDARY:RW,%DB_ENSLIB:R"
 if '##class(Security.Roles).Exists("CrunchCoDemo") { set sc=##class(Security.Roles).Create("CrunchCoDemo","Warehouse Monday online demo visitor",res) if 'sc { write "DEMOSETUP FAIL role",! } }
 set roles="CrunchCoDemo,CrunchCoWarehouseLead,SC_SC_Business_User,SC_SC_KPI_Select,SC_SC_API_Analytics,SC_SC_API_CRUD,SC_SC_Dictionary_Select,%EnsRole_Monitor"
 if ##class(Security.Users).Exists("demo") { kill p set p("Password")="__PW__",p("Roles")=roles,p("NameSpace")="SC",p("Enabled")=1 set sc=##class(Security.Users).Modify("demo",.p) } else { set sc=##class(Security.Users).Create("demo",roles,"__PW__","Warehouse Monday online demo","SC") }
 if 'sc { write "DEMOSETUP FAIL user",! }
 // the published default superuser password is useless from outside (the gate never forwards it), but change it anyway
 kill p set p("Password")="__SUPW__" set sc=##class(Security.Users).Modify("superuser",.p) if 'sc { write "DEMOSETUP FAIL su",! }
 // default accounts with published passwords: off (the gate forwards no credentials, this is defence in depth)
 for u="_SYSTEM","Admin" { if ##class(Security.Users).Exists(u) { kill p set p("Enabled")=0 set sc=##class(Security.Users).Modify(u,.p) if 'sc { write "DEMOSETUP FAIL disable",! } } }
 zn "SC"
 for g="SELECT ON SCHEMA SC_Data","SELECT ON SCHEMA CrunchCo_Data","SELECT ON SCHEMA CrunchCo_BI","SELECT ON SCHEMA Ens","SELECT ON SCHEMA Ens_Config","INSERT,UPDATE ON SCHEMA SC_Data","INSERT,UPDATE ON SCHEMA CrunchCo_Data" { set r=##class(%SQL.Statement).%ExecDirect(,"GRANT "_g_" TO CrunchCoDemo") if r.%SQLCODE<0 { write "DEMOSETUP FAIL grant ",g,! } }
 write "DEMOSETUP OK",!
