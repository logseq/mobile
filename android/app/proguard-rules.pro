# Firebase discovers ML Kit registrars by name and calls their no-arg constructors.
-keep class * implements com.google.firebase.components.ComponentRegistrar {
    public <init>();
}

# The formula parser instantiates this macro provider and invokes its methods reflectively.
-keep class org.scilab.forge.jlatexmath.NewCommandMacro { *; }

# JGit's optional desktop JMX hook is disabled in LocalGraphHistory before use.
# Remove that hook from Android release builds, preserving missing-class errors
# for every other library path.
-assumenosideeffects class org.eclipse.jgit.util.Monitoring {
    public static *** registerMBean(java.lang.Object, java.lang.String) return null;
}
-checkdiscard class org.eclipse.jgit.util.Monitoring
# These are the exact desktop-only types in JGit's removed JMX hook.
# verifyReleaseGitApk/verifyReleaseGitBundle reject any surviving DEX reference.
-dontwarn java.lang.management.ManagementFactory
-dontwarn javax.management.InstanceAlreadyExistsException
-dontwarn javax.management.InstanceNotFoundException
-dontwarn javax.management.JMException
-dontwarn javax.management.MBeanRegistrationException
-dontwarn javax.management.MBeanServer
-dontwarn javax.management.MalformedObjectNameException
-dontwarn javax.management.NotCompliantMBeanException
-dontwarn javax.management.ObjectInstance
-dontwarn javax.management.ObjectName
