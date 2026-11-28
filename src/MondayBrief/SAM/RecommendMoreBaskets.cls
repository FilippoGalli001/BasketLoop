/// Scenario Analysis recommendation rule: the option that serves more baskets by the ship-by date, then the one with
/// more margin. Returns "A", "B" or "equal" as the Scenario Analysis Module expects. Sam still chooses: the impacts
/// also show how many baskets already late each option leaves out.
Class MondayBrief.SAM.RecommendMoreBaskets Extends Ens.Rule.Definition
{

Parameter RuleAssistClass = "Ens.Rule.GeneralBusinessRuleAssist";

XData RuleDefinition [ XMLNamespace = "http://www.intersystems.com/rule" ]
{
<ruleDefinition alias="" context="SC.Core.BP.Message.ComparatorContext" production="">
<ruleSet name="" effectiveBegin="" effectiveEnd="">
<rule name="baskets" disabled="false">
<when condition="(+optionA.christmasBaskets)&gt;(+optionB.christmasBaskets)">
<return>"A"</return>
</when>
<when condition="(+optionA.christmasBaskets)&lt;(+optionB.christmasBaskets)">
<return>"B"</return>
</when>
</rule>
<rule name="margin" disabled="false">
<when condition="(+optionA.christmasMargin)&gt;(+optionB.christmasMargin)">
<return>"A"</return>
</when>
<when condition="(+optionA.christmasMargin)&lt;(+optionB.christmasMargin)">
<return>"B"</return>
</when>
</rule>
<return>"equal"</return>
</ruleSet>
</ruleDefinition>
}

}
