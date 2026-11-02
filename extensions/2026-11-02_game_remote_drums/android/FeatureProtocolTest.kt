package com.wuxianqin.app.features

// Dependency-free main, runnable with kotlinc + java. Also easily ported to JUnit.
fun main() {
    check(FeatureProtocol.note(0,60,96)=="XN,0,60,96\n")
    check(FeatureProtocol.note(1,72,0)=="XN,1,72,0\n")
    check(FeatureProtocol.game(3,true)=="XG,3,1\n")
    check(runCatching { FeatureProtocol.note(8,60,96) }.isFailure)
    check(FeatureProtocol.parse("XOK\n")==FeatureProtocol.Reply.Ok)
    check(FeatureProtocol.parse("STATE,1,8,48")==null)
    check(FeatureProtocol.parse("XGS,1,0,0,60,62,48,0,0,0,0,12") is FeatureProtocol.Reply.Game)
    check((FeatureProtocol.parse("XGS,0,1,1,60,128,0,2,0,0,0,2") as FeatureProtocol.Reply.Game).preview==null)
    check(FeatureProtocol.parse("XGS,1,0,0,60,129,48,0,0,0,0,12")==null)
    check(FeatureProtocol.parse("XERR,9")==null)
    println("PASS FeatureProtocol encoding and strict parsing")
}
