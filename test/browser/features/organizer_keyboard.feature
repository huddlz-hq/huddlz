@browser_smoke @organizer_browser
Feature: Organizer controls with a keyboard
  Scenario: Format and visibility choices work without a mouse
    Given I have opened a new huddl as its group organizer
    When I tab into the format choices and choose virtual with an arrow key
    Then the virtual choice has visible keyboard focus and reveals the online link
    When I enable recurrence and members only using Space
    Then both switches stay focused when changed and expose their checked state

  Scenario: Handing over a group is confirmed without a mouse
    Given I have opened the settings of my group, which "Hana Hiker" has joined
    When I choose "Hana Hiker" and ask to transfer the group by keyboard
    Then Tab moves through the transfer question and no further
    When I dismiss the confirmation with Escape
    Then I am back where I asked to transfer, with "Hana Hiker" still chosen
