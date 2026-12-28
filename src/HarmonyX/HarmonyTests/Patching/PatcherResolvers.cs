using System;
using System.Reflection;
using System.Runtime.InteropServices;
using HarmonyLib.Public.Patching;
using NUnit.Framework;

namespace HarmonyLibTests.Patching
{
	[TestFixture]
	public class PatcherResolvers
	{
		[Test]
		public void DefaultResolversPreserveAnExistingPatcher()
		{
			AssertResolverPreserves(typeof(PatcherResolvers).GetMethod(nameof(ManagedTarget))!,
				ManagedMethodPatcher.TryResolve);
			AssertResolverPreserves(typeof(PatcherResolvers).GetMethod(nameof(NativeTarget))!,
				NativeDetourMethodPatcher.TryResolve);
		}

		public static void ManagedTarget()
		{
		}

		[DllImport("resolver-test")]
		public static extern void NativeTarget();

		private static void AssertResolverPreserves(
			MethodBase original,
			EventHandler<PatchManager.PatcherResolverEventArgs> resolver)
		{
			var expected = new ManagedMethodPatcher(original);
			var args = new PatchManager.PatcherResolverEventArgs
			{
				Original = original,
				MethodPatcher = expected
			};

			resolver(null, args);

			Assert.AreSame(expected, args.MethodPatcher);
		}
	}
}
