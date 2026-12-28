using System;
using System.Linq;
using System.Reflection;
using System.Reflection.Emit;
using System.Runtime.InteropServices;
using System.Threading;
using HarmonyLib;
using NUnit.Framework;

namespace HarmonyLibTests.Tools
{
	[TestFixture, NonParallelizable]
	public class TestDelegateTypeFactory
	{
		[Test]
		public void ConcurrentMethodRequestsShareOneCachedType()
		{
			using (var start = new ManualResetEventSlim())
			using (var ready = new CountdownEvent(8))
			{
				var method = typeof(TestDelegateTypeFactory).GetMethod(nameof(CacheFixture));
				var results = new Type[8];
				var errors = new Exception[8];
				var threads = Enumerable.Range(0, 8).Select(i => new Thread(() =>
				{
					ready.Signal();
					start.Wait();
					try { results[i] = DelegateTypeFactory.instance.CreateDelegateType(method); }
					catch (Exception exception) { errors[i] = exception; }
				}) { IsBackground = true }).ToArray();
				foreach (var thread in threads) thread.Start();
				try { Assert.That(ready.Wait(5000), Is.True); }
				finally { start.Set(); }
				foreach (var thread in threads) Assert.That(thread.Join(5000), Is.True);
				Assert.That(errors.All(error => error == null), Is.True);
				Assert.That(results[0], Is.Not.Null);
				Assert.That(results.Distinct().Count(), Is.EqualTo(1));
				Assert.That(DelegateTypeFactory.instance.CreateDelegateType(method), Is.SameAs(results[0]));
				var cdecl = DelegateTypeFactory.instance.CreateDelegateType(method, CallingConvention.Cdecl);
				Assert.That(cdecl, Is.Not.SameAs(results[0]));
				Assert.That(cdecl.GetCustomAttribute<UnmanagedFunctionPointerAttribute>().CallingConvention, Is.EqualTo(CallingConvention.Cdecl));
			}
		}

		public static int CacheFixture(int value) => value + 1;

		[Test]
		public void ConcurrentEmittedDelegatesHaveUniqueNames()
		{
#if NETFRAMEWORK
			var assembly = AppDomain.CurrentDomain.DefineDynamicAssembly(new AssemblyName("DelegateFixture"), AssemblyBuilderAccess.Run);
#else
			var assembly = AssemblyBuilder.DefineDynamicAssembly(new AssemblyName("DelegateFixture"), AssemblyBuilderAccess.Run);
#endif
			var dynamicType = assembly.DefineDynamicModule("Fixture").DefineType("Value", TypeAttributes.Public).CreateType();
			var gate = typeof(DelegateTypeFactory).GetField("DynamicDelegateLock", BindingFlags.Static | BindingFlags.NonPublic).GetValue(null);
			var counter = typeof(DelegateTypeFactory).GetField("counter", BindingFlags.Static | BindingFlags.NonPublic);
			var errors = new System.Collections.Generic.List<Exception>();
			Type firstType = null, secondType = null;
			var first = new Thread(() => { try { firstType = DelegateTypeFactory.instance.CreateDelegateType(dynamicType, Type.EmptyTypes); } catch (Exception e) { lock (errors) errors.Add(e); } });
			var second = new Thread(() => { try { secondType = DelegateTypeFactory.instance.CreateDelegateType(dynamicType, Type.EmptyTypes); } catch (Exception e) { lock (errors) errors.Add(e); } });
			Monitor.Enter(gate);
			try
			{
				var baseline = (int)counter.GetValue(null);
				first.Start();
				WaitForCounter(counter, baseline + 1);
				second.Start();
				WaitForCounter(counter, baseline + 2);
			}
			finally { Monitor.Exit(gate); }
			Assert.That(first.Join(5000) && second.Join(5000), Is.True);
			Assert.That(errors, Is.Empty);
			Assert.That(firstType, Is.Not.Null);
			Assert.That(secondType, Is.Not.EqualTo(firstType));
		}

		private static void WaitForCounter(FieldInfo counter, int expected)
		{
			var deadline = DateTime.UtcNow.AddSeconds(5);
			while ((int)counter.GetValue(null) != expected && DateTime.UtcNow < deadline)
				Thread.Sleep(1);
			Assert.That((int)counter.GetValue(null), Is.EqualTo(expected));
		}
	}
}
