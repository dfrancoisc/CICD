/// Demo: a patient intake form.
Class HCCSCDemo.Intake Extends Ens.Request
{

Property FullName As %String(MAXLEN = 200);

Property Age As %Integer;

Property IntakeNurse As %String(MAXLEN = 100);

Property Allergies As list Of HCCSCDemo.Allergy;

}
