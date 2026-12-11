/// Demo: turns an intake form into an admission record.
Class HCCSCDemo.PatientIntakeToAdmission Extends Ens.DataTransformDTL [ DependsOn = (HCCSCDemo.Intake, HCCSCDemo.Admission) ]
{

Parameter IGNOREMISSINGSOURCE = 1;

Parameter REPORTERRORS = 1;

Parameter TREATEMPTYREPEATINGFIELDASNULL = 0;

XData DTL [ XMLNamespace = "http://www.intersystems.com/dtl" ]
{
<transform sourceClass='HCCSCDemo.Intake' targetClass='HCCSCDemo.Admission' create='new' language='objectscript' >
<assign value='source.FullName' property='target.PatientName' action='set' />
<if condition='source.Age&gt;18' >
<true>
<assign value='"Adult"' property='target.Category' action='set' />
</true>
</if>
<foreach property='source.Allergies()' key='k1' >
<assign value='source.Allergies.(k1).Description' property='target.Allergies.(k1)' action='set' />
</foreach>
</transform>
}

}
